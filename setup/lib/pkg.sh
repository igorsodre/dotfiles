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

native_installed() {
	case "$PACKAGE_MANAGER" in
		pacman) pacman -Qq "$1" >/dev/null 2>&1 || pacman -Qqg "$1" >/dev/null 2>&1 ;;
		apt) dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'ok installed' ;;
		dnf | zypper) rpm -q --whatprovides "$1" >/dev/null 2>&1 ;;
	esac
}

native_install() {
	case "$PACKAGE_MANAGER" in
		pacman) as_root pacman -S --needed --noconfirm "$@" ;;
		apt) as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
		dnf) as_root dnf install -y "$@" ;;
		zypper) as_root zypper --non-interactive install --no-recommends "$@" ;;
	esac
}

# install_native <names...>: installs the missing ones; when the batch fails, retries one by one and names the failures.
install_native() {
	local name missing=() failed=()
	for name in "$@"; do native_installed "$name" || missing+=("$name"); done
	if [[ ${#missing[@]} == 0 ]]; then
		info "ok: $*"
		return 0
	fi
	native_install "${missing[@]}" && return 0
	[[ ${#missing[@]} == 1 ]] && { warn "could not install ${missing[0]}"; return 1; }
	for name in "${missing[@]}"; do
		native_install "$name" || failed+=("$name")
	done
	[[ ${#failed[@]} == 0 ]] && return 0
	warn "could not install: ${failed[*]}"
	return 1
}

aur_helper() {
	if has paru; then echo paru; elif has yay; then echo yay; else return 1; fi
}

install_aur() {
	local missing=() name helper
	for name in "$@"; do pacman -Qq "$name" >/dev/null 2>&1 || missing+=("$name"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $* (AUR)"; return 0; }
	helper="$(aur_helper)" || { warn "no AUR helper for: ${missing[*]} (the system step installs yay)"; return 1; }
	run "$helper" -S --needed --noconfirm --answerdiff None --answerclean None --removemake "${missing[@]}"
}

install_flatpak() {
	local missing=() id
	for id in "$@"; do flatpak info "$id" >/dev/null 2>&1 || missing+=("$id"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $* (Flatpak)"; return 0; }
	has flatpak || { warn "flatpak is missing, so these were skipped: ${missing[*]}"; return 1; }
	# The container tests set this: Flatpak runtimes are gigabytes and need a session bus.
	[[ -n "${DOTFILES_TEST_SKIP_FLATPAK:-}" ]] && { info "test run: not installing ${missing[*]}"; return 0; }
	run flatpak install --user -y --noninteractive flathub "${missing[@]}"
}

# install_cells <cells...>: each cell from packages.txt; returns 1 when anything failed, after trying everything.
install_cells() {
	local cell word natives=() aurs=() flatpaks=() functions=() status=0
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
		"$fn" || status=1
	done
	return $status
}
