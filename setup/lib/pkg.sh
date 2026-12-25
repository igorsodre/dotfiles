# Package helpers for setup.sh on Linux. Needs PACKAGE_MANAGER and the helpers in core.sh.

PACKAGES_FILE="$REPO_DIR/setup/packages.txt"

# packages_for <groups...>: prints the cells of this package manager's column for the given groups, one per line.
packages_for() {
	local column
	case "$PACKAGE_MANAGER" in
		pacman) column=3 ;;
		apt) column=4 ;;
		dnf) column=5 ;;
		zypper) column=6 ;;
		*) return 1 ;;
	esac
	local wanted=" $* "
	grep -v '^#' "$PACKAGES_FILE" | while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		local group="${line%%|*}"
		[[ "$wanted" == *" $group "* ]] || continue
		printf '%s\n' "$(cut -d'|' -f"$column" <<<"$line")"
	done
}

# Packages that conflict with one already installed that does the same job. docker-ce, docker-desktop and their plugins come from
# Docker's own repository.
SATISFIED_BY="libreoffice-fresh:libreoffice-still tealdeer:tldr docker.io:docker-ce moby-engine:docker-ce docker.io:docker-desktop moby-engine:docker-desktop docker-buildx:docker-buildx-plugin docker-compose-v2:docker-compose-plugin docker-compose:docker-compose-plugin"

native_installed() {
	local pair
	for pair in $SATISFIED_BY; do
		[[ "$1" == "${pair%%:*}" ]] && native_installed_exactly "${pair#*:}" && return 0
	done
	native_installed_exactly "$1"
}

native_installed_exactly() {
	case "$PACKAGE_MANAGER" in
		pacman) pacman -Qq "$1" >/dev/null 2>&1 || pacman -Qqg "$1" >/dev/null 2>&1 ;;
		# Ubuntu's firefox deb only installs the snap; Mozilla's deb replaces it.
		apt) dpkg-query -W -f='${Status} ${Version}' "$1" 2>/dev/null | grep 'ok installed' | grep -qv snap ;;
		dnf | zypper) rpm -q --whatprovides "$1" >/dev/null 2>&1 ;;
	esac
}

native_install() {
	case "$PACKAGE_MANAGER" in
		pacman) as_root pacman -S --needed --noconfirm "$@" ;;
		apt) as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --allow-downgrades --no-remove "$@" ;;
		dnf) as_root dnf install -y "$@" ;;
		zypper) as_root zypper --non-interactive install --no-recommends "$@" ;;
	esac
}

# native_available <name>: true when the package manager has the package (installed or not).
native_available() {
	case "$PACKAGE_MANAGER" in
		pacman) pacman -Si "$1" >/dev/null 2>&1 || pacman -Sg "$1" >/dev/null 2>&1 ;;
		# grep -q would stop reading early, and under pipefail apt-cache's SIGPIPE then fails the pipe.
		apt) apt-cache show --no-all-versions "$1" 2>/dev/null | grep '^Package:' >/dev/null ;;
		dnf) dnf -q info "$1" >/dev/null 2>&1 ;;
		zypper) zypper --non-interactive -q search -x -t package "$1" >/dev/null 2>&1 ;;
	esac
}

# The package by this exact name, not another package that provides the name.
native_installed_named() {
	case "$PACKAGE_MANAGER" in
		pacman) [[ "$(pacman -Qq "$1" 2>/dev/null)" == "$1" ]] ;;
		apt) native_installed_exactly "$1" ;;
		dnf | zypper) rpm -q "$1" >/dev/null 2>&1 ;;
	esac
}

# Succeeds when no other installed package depends on the packages.
native_removable() {
	case "$PACKAGE_MANAGER" in
		pacman) pacman -Rp "$@" >/dev/null 2>&1 ;;
		apt) dpkg --dry-run --remove "$@" >/dev/null 2>&1 ;;
		dnf | zypper) rpm -e --test "$@" >/dev/null 2>&1 ;;
	esac
}

native_remove() {
	case "$PACKAGE_MANAGER" in
		pacman) as_root pacman -Rns --noconfirm "$@" ;;
		apt) as_root env DEBIAN_FRONTEND=noninteractive apt-get remove -y "$@" ;;
		dnf) as_root dnf remove -y "$@" ;;
		zypper) as_root zypper --non-interactive remove "$@" ;;
	esac
}

# remove_cells <cells...>: removes the installed packages of each cell together when no other installed package needs them; keeps and names the others.
remove_cells() {
	local cell name names status=0
	for cell in "$@"; do
		names=()
		for name in $cell; do
			[[ "$name" == - ]] || ! native_installed_named "$name" || names+=("$name")
		done
		[[ ${#names[@]} == 0 ]] && continue
		if native_removable "${names[@]}"; then
			native_remove "${names[@]}" || { warn "could not remove ${names[*]}"; status=1; }
		else
			warn "${names[*]} stays installed, because another installed package needs it"
		fi
	done
	return $status
}

# install_native <names...>: installs the missing ones; when the batch fails, retries one by one and names the failures.
install_native() {
	local name missing=() broken=()
	for name in "$@"; do native_installed "$name" || missing+=("$name"); done
	if [[ ${#missing[@]} == 0 ]]; then
		info "ok: $*"
		return 0
	fi
	native_install "${missing[@]}" && return 0
	[[ ${#missing[@]} == 1 ]] && { warn "could not install ${missing[0]}"; return 1; }
	for name in "${missing[@]}"; do
		native_install "$name" || broken+=("$name")
	done
	[[ ${#broken[@]} == 0 ]] && return 0
	warn "could not install: ${broken[*]}"
	return 1
}

aur_helper() {
	if has yay; then echo yay; elif has paru; then echo paru; else return 1; fi
}

install_aur() {
	local missing=() name helper
	for name in "$@"; do pacman -Qq "$name" >/dev/null 2>&1 || missing+=("$name"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $* (AUR)"; return 0; }
	helper="$(aur_helper)" || { warn "no AUR helper for: ${missing[*]} (the system step installs yay)"; return 1; }
	if [[ "$helper" == yay ]]; then
		run yay -S --needed --noconfirm --answerdiff None --answerclean None --removemake "${missing[@]}"
	else
		run paru -S --needed --noconfirm --skipreview --removemake "${missing[@]}"
	fi
}

# Flatpak runtimes are gigabytes and need a session bus, which test containers do not have, so a test run only records the ids.
FLATPAK_TEST_LIST="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-test-flatpaks"

flatpak_installed() {
	if [[ -n "${DOTFILES_TEST_SKIP_FLATPAK:-}" ]]; then grep -qx "$1" "$FLATPAK_TEST_LIST" 2>/dev/null; return; fi
	flatpak info "$1" >/dev/null 2>&1
}

install_flatpak() {
	local missing=() id
	for id in "$@"; do flatpak_installed "$id" || missing+=("$id"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $* (Flatpak)"; return 0; }
	has flatpak || { warn "flatpak is missing, so these were skipped: ${missing[*]}"; return 1; }
	if [[ -n "${DOTFILES_TEST_SKIP_FLATPAK:-}" ]]; then
		info "test run: not installing ${missing[*]}"
		[[ "$DRY_RUN" == 1 ]] || { mkdir -p "${FLATPAK_TEST_LIST%/*}" && printf '%s\n' "${missing[@]}" >> "$FLATPAK_TEST_LIST"; }
		return 0
	fi
	run flatpak install --user -y --noninteractive flathub "${missing[@]}"
}

# alternative_present <mise:tool | uv:package | flatpak:id>
alternative_present() {
	case "$1" in
		mise:*) mise where "${1#mise:}" >/dev/null 2>&1 ;;
		uv:*) uv tool list 2>/dev/null | grep "^${1#uv:} " >/dev/null ;;
		flatpak:*) flatpak_installed "${1#flatpak:}" ;;
		*) return 1 ;;
	esac
}

# install_cells <cells...>: each cell from packages.txt; returns 1 when anything failed, after trying everything.
install_cells() {
	local cell word natives=() aurs=() flatpaks=() functions=() fallbacks=() alternatives=() status=0 failed=0
	for cell in "$@"; do
		for word in $cell; do
			case "$word" in
				-) ;;
				aur:*) aurs+=("${word#aur:}") ;;
				flatpak:*) flatpaks+=("${word#flatpak:}") ;;
				fn:*) functions+=("${word#fn:}") ;;
				*/*)
					if native_installed "${word%%/*}"; then natives+=("${word%%/*}")
					elif alternative_present "${word#*/}"; then alternatives+=("${word#*/}")
					elif native_available "${word%%/*}"; then fallbacks+=("$word")
					else alternatives+=("${word#*/}"); fi
					;;
				*) natives+=("$word") ;;
			esac
		done
	done
	if [[ ${#natives[@]} -gt 0 ]]; then install_native "${natives[@]}" || status=1; fi
	if [[ ${#fallbacks[@]} -gt 0 ]]; then
		if ! native_install "${fallbacks[@]%%/*}"; then
			for word in "${fallbacks[@]}"; do native_install "${word%%/*}" || true; done
		fi
		# A dry run installed nothing, so it cannot tell which fallbacks would fail.
		[[ "$DRY_RUN" == 1 ]] && fallbacks=()
		for word in "${fallbacks[@]}"; do
			native_installed "${word%%/*}" && continue
			info "${word%%/*} did not install, so it comes from ${word#*/}"
			alternatives+=("${word#*/}")
		done
	fi
	if [[ ${#aurs[@]} -gt 0 ]]; then install_aur "${aurs[@]}" || status=1; fi
	if [[ ${#flatpaks[@]} -gt 0 ]]; then install_flatpak "${flatpaks[@]}" || status=1; fi
	local fn
	for fn in $(printf '%s\n' ${functions[@]+"${functions[@]}"} | sort -u); do
		part "$fn"
	done
	if [[ ${#alternatives[@]} -gt 0 ]]; then install_alternatives "${alternatives[@]}" || status=1; fi
	[[ $status == 0 && $failed == 0 ]]
}

# install_alternatives <mise:tool | uv:package | flatpak:id...>: for packages this system cannot install. They run after the fn: cells,
# which install mise and uv. The mise tools go in their own file so the repo's linked mise config stays as it is.
install_alternatives() {
	local alt mise_tools=() uv_packages=() flatpaks=() present=() status=0
	for alt in "$@"; do
		case "$alt" in
			flatpak:*) flatpaks+=("${alt#flatpak:}") ;;
			mise:*) if alternative_present "$alt"; then present+=("$alt"); else mise_tools+=("${alt#mise:}@latest"); fi ;;
			uv:*) if alternative_present "$alt"; then present+=("$alt"); else uv_packages+=("${alt#uv:}"); fi ;;
			*) warn "unknown alternative: $alt"; status=1 ;;
		esac
	done
	if [[ ${#flatpaks[@]} -gt 0 ]]; then install_flatpak "${flatpaks[@]}" || status=1; fi
	if [[ ${#present[@]} -gt 0 ]]; then info "ok: ${present[*]} (no system package)"; fi
	[[ ${#mise_tools[@]} == 0 && ${#uv_packages[@]} == 0 ]] && return $status
	info "no system package, so these come from mise or uv: ${mise_tools[*]} ${uv_packages[*]}"
	if [[ ${#mise_tools[@]} -gt 0 ]]; then
		if has mise || [[ "$DRY_RUN" == 1 ]]; then
			run mise use -g --path "${XDG_CONFIG_HOME:-$HOME/.config}/mise/conf.d/setup-alternatives.toml" "${mise_tools[@]}" || status=1
		else warn "mise is missing for: ${mise_tools[*]}"; status=1; fi
	fi
	for alt in ${uv_packages[@]+"${uv_packages[@]}"}; do
		if has uv || [[ "$DRY_RUN" == 1 ]]; then run uv tool install "$alt" || status=1
		else warn "uv is missing for: $alt"; status=1; fi
	done
	return $status
}
