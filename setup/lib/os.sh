# Shared by setup.sh and vscode/install.sh. Needs OS (linux or darwin) and OS_RELEASE_FILE set by the caller.

os_release_field() {
	[[ -r "$OS_RELEASE_FILE" ]] || return 0
	sed -nE "s/^$1=[\"']?([^\"']*)[\"']?\$/\\1/p" "$OS_RELEASE_FILE" | head -n 1
}

detect_package_manager() {
	if [[ "$OS" == darwin ]]; then
		echo brew
		return
	fi
	local word
	for word in $(os_release_field ID) $(os_release_field ID_LIKE); do
		case "$word" in
			arch | manjaro | endeavouros | cachyos) echo pacman; return ;;
			debian | ubuntu | linuxmint | pop) echo apt; return ;;
			fedora | rhel | centos | rocky | almalinux) echo dnf; return ;;
			opensuse* | suse | sles) echo zypper; return ;;
			alpine) echo apk; return ;;
		esac
	done
	local manager
	for manager in pacman apt-get dnf zypper apk; do
		command -v "$manager" >/dev/null 2>&1 && { echo "${manager%-get}"; return; }
	done
	echo none
}

has_os_id() {
	[[ " $(os_release_field ID) $(os_release_field ID_LIKE) " == *" $1 "* ]]
}

machine_arch() {
	case "$(uname -m)" in
		x86_64 | amd64) echo x64 ;;
		aarch64 | arm64) echo arm64 ;;
		*) echo other ;;
	esac
}
