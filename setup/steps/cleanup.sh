# ./setup.sh cleanup: removes themes, fonts and packages that earlier setups left on a Plasma machine and that the
# current look does not use. It lists everything first and deletes only after a typed "yes".

CLEANUP_LIST=""
CLEANUP_ROOT_LIST=""

# cleanup_except <folder> <names to keep...>: lists every entry of folder except the kept ones.
cleanup_except() {
	local dir="$1" entry keep name
	shift
	[[ -d "$dir" ]] || return 0
	for entry in "$dir"/* "$dir"/.[!.]*; do
		[[ -e "$entry" || -L "$entry" ]] || continue
		name="${entry##*/}"
		for keep in "$@"; do
			# shellcheck disable=SC2053 # keep entries are glob patterns
			[[ "$name" == $keep ]] && continue 2
		done
		CLEANUP_LIST+="$entry"$'\n'
	done
}

cleanup_match() {
	local dir="$1" pattern="$2" entry
	[[ -d "$dir" ]] || return 0
	for entry in "$dir"/*; do
		[[ -e "$entry" ]] || continue
		printf '%s\n' "${entry##*/}" | grep -qiE "$pattern" && CLEANUP_LIST+="$entry"$'\n'
	done
	return 0
}

collect_cleanup() {
	local data="${XDG_DATA_HOME:-$HOME/.local/share}" config="${XDG_CONFIG_HOME:-$HOME/.config}"
	cleanup_except "$config/Kvantum" kvantum.kvconfig Orchis-dark
	cleanup_except "$data/aurorae/themes" Orchis-dark_Nvidia
	cleanup_except "$data/color-schemes" OrchisDark.colors
	cleanup_except "$data/icons" Magna-Dark-Icons hicolor default
	cleanup_except "$data/themes"
	cleanup_except "$data/plasma/desktoptheme" Orchis-dark
	cleanup_except "$data/plasma/look-and-feel" com.github.vinceliuice.Orchis-dark Sweet-Mars
	cleanup_except "$data/konsole" Sodre.profile MonaLisa.colorscheme default.keytab 'bookmarks*'
	cleanup_match "$data/fonts" 'powerline|nerd font complete|^3270'
	[[ -d /usr/share/fonts/custom ]] && ! pacman_owns /usr/share/fonts/custom && CLEANUP_ROOT_LIST+="/usr/share/fonts/custom"$'\n'
	return 0
}

pacman_owns() { has pacman && pacman -Qo "$1" >/dev/null 2>&1; }

step_cleanup() {
	collect_cleanup
	local packages=()
	if has pacman && pacman -Q samba >/dev/null 2>&1; then packages+=(samba); fi
	local colorls=0
	has gem && gem list -i '^colorls$' >/dev/null 2>&1 && colorls=1
	if [[ -z "$CLEANUP_LIST$CLEANUP_ROOT_LIST" && ${#packages[@]} == 0 && $colorls == 0 ]]; then
		info "nothing to clean up"
		return 0
	fi
	say "These files and folders are not used by the current look and will be deleted:"
	printf '%s' "$CLEANUP_LIST$CLEANUP_ROOT_LIST" | while IFS= read -r path; do
		[[ -n "$path" ]] && printf '  %6s  %s\n' "$(du -sh "$path" 2>/dev/null | cut -f1)" "$path"
	done
	[[ ${#packages[@]} -gt 0 ]] && say "Packages to remove: ${packages[*]}"
	[[ $colorls == 1 ]] && say "Ruby gem to remove: colorls (lsd replaces it)"
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] nothing deleted"; return 0; fi
	ask_yes "Delete everything listed above?" || { info "nothing deleted"; return 0; }
	printf '%s' "$CLEANUP_LIST" | while IFS= read -r path; do [[ -n "$path" ]] && rm -rf -- "$path"; done
	printf '%s' "$CLEANUP_ROOT_LIST" | while IFS= read -r path; do [[ -n "$path" ]] && as_root rm -rf -- "$path"; done
	[[ ${#packages[@]} -gt 0 ]] && as_root pacman -Rns --noconfirm "${packages[@]}"
	[[ $colorls == 1 ]] && gem uninstall -x colorls
	has fc-cache && fc-cache -f >/dev/null
	info "deleted"
}
