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
	cleanup_except "$config/Kvantum" kvantum.kvconfig "$KVANTUM_THEME"
	cleanup_except "$data/aurorae/themes" "$DECORATION_THEME"
	cleanup_except "$data/color-schemes" "$COLOR_SCHEME.colors"
	cleanup_except "$data/icons" "$ICON_THEME" hicolor default
	cleanup_except "$data/themes"
	cleanup_except "$data/plasma/desktoptheme" "$DESKTOP_THEME"
	cleanup_except "$data/plasma/look-and-feel" "$LOOK_AND_FEEL" "$SPLASH_THEME"
	cleanup_except "$data/konsole" Sodre.profile MonaLisa.colorscheme default.keytab 'bookmarks*'
	cleanup_match "$data/fonts" 'powerline|nerd font complete|^3270'
	[[ -d /usr/share/fonts/custom ]] && ! pacman_owns /usr/share/fonts/custom && CLEANUP_ROOT_LIST+="/usr/share/fonts/custom"$'\n'
	[[ -d "$config/klassy" ]] && CLEANUP_LIST+="$config/klassy"$'\n'
	unowned_klassy
	return 0
}

# Klassy was built from source with make install, so no package owns its files.
unowned_klassy() {
	has pacman || return 0
	local path
	while IFS= read -r path; do
		pacman_owns "$path" || CLEANUP_ROOT_LIST+="$path"$'\n'
	done < <(find /usr/bin /usr/lib /usr/share -iname '*klassy*' -prune -print 2>/dev/null)
}

# samba is only offered when it was installed on purpose and no package needs it.
samba_removable() {
	has pacman && pacman -Qqe samba >/dev/null 2>&1 && LC_ALL=C pacman -Qi samba | grep -q '^Required By *: None'
}

# Prints the gem command whose Ruby has colorls. setup.sh takes asdf's shims off PATH, so its Ruby is checked by path.
colorls_gem() {
	local gem
	for gem in "$(command -v gem)" "${ASDF_DATA_DIR:-$HOME/.asdf}/shims/gem"; do
		[[ -x "$gem" ]] && "$gem" list -i '^colorls$' >/dev/null 2>&1 && { echo "$gem"; return 0; }
	done
	return 1
}

pacman_owns() { has pacman && pacman -Qo "$1" >/dev/null 2>&1; }

step_cleanup() {
	collect_cleanup
	local packages=()
	if samba_removable; then packages+=(samba); fi
	local colorls=0 gem
	gem="$(colorls_gem)" && colorls=1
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
	if has fc-cache; then fc-cache -f >/dev/null; fi
	local status=0
	if [[ $colorls == 1 ]]; then "$gem" uninstall -x colorls || status=1; fi
	if [[ ${#packages[@]} -gt 0 ]]; then as_root pacman -Rns --noconfirm "${packages[@]}" || status=1; fi
	info "deleted"
	return $status
}
