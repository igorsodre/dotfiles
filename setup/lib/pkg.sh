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

# Packages that conflict with one already installed that does the same job. docker-ce and its plugins come from Docker's own repository.
SATISFIED_BY="tealdeer:tldr docker.io:docker-ce moby-engine:docker-ce docker-buildx:docker-buildx-plugin docker-compose-v2:docker-compose-plugin docker-compose:docker-compose-plugin"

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

install_flatpak() {
	local missing=() id
	for id in "$@"; do flatpak info "$id" >/dev/null 2>&1 || missing+=("$id"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $* (Flatpak)"; return 0; }
	has flatpak || { warn "flatpak is missing, so these were skipped: ${missing[*]}"; return 1; }
	# Flatpak runtimes are gigabytes and need a session bus, which test containers do not have.
	[[ -n "${DOTFILES_TEST_SKIP_FLATPAK:-}" ]] && { info "test run: not installing ${missing[*]}"; return 0; }
	run flatpak install --user -y --noninteractive flathub "${missing[@]}"
}

# install_cells <cells...>: each cell from packages.txt; returns 1 when anything failed, after trying everything.
install_cells() {
	local cell word natives=() aurs=() flatpaks=() functions=() status=0 failed=0
	for cell in "$@"; do
		for word in $cell; do
			case "$word" in
				-) ;;
				aur:*) aurs+=("${word#aur:}") ;;
				flatpak:*) flatpaks+=("${word#flatpak:}") ;;
				fn:*) functions+=("${word#fn:}") ;;
				*) natives+=("$word") ;;
			esac
		done
	done
	if [[ ${#natives[@]} -gt 0 ]]; then install_native "${natives[@]}" || status=1; fi
	if [[ ${#aurs[@]} -gt 0 ]]; then install_aur "${aurs[@]}" || status=1; fi
	if [[ ${#flatpaks[@]} -gt 0 ]]; then install_flatpak "${flatpaks[@]}" || status=1; fi
	local fn
	for fn in $(printf '%s\n' ${functions[@]+"${functions[@]}"} | sort -u); do
		part "$fn"
	done
	[[ $status == 0 && $failed == 0 ]]
}
