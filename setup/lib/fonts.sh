# Shared by setup.sh and vscode/install.sh. Needs OS (linux or darwin).

NERD_FONTS_VERSION=v3.5.1
# sha256 of each archive in this Nerd Fonts release, from the GitHub release assets.
nerd_font_sha256() {
	case "$1" in
		FiraCode) echo 68e3bd6164864b8b514605bc34e3a87ac401c8c48682fcce6478c70263340207 ;;
		JetBrainsMono) echo 04d5e8f903693f9dd13e16f867e994834e681eb3c72c0d337a770dcda09010cf ;;
		Hack) echo cdd389472e10e2261520140ff1b382b4f8a226af5fd0b2735b975d31151d9c3c ;;
		*) return 1 ;;
	esac
}

nerd_font_dir() {
	if [[ "$OS" == darwin ]]; then
		echo "$HOME/Library/Fonts"
	else
		echo "${XDG_DATA_HOME:-$HOME/.local/share}/fonts/$1NerdFont"
	fi
}

sha256_of() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | cut -d ' ' -f 1
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 "$1" | cut -d ' ' -f 1
	else
		python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
	fi
}

# download_checked <url> <file> <sha256>: downloads the file and keeps it only when its sha256 matches.
download_checked() {
	if ! curl -fsSL --retry 3 -o "$2" "$1"; then
		echo "could not download $1" >&2
		return 1
	fi
	if [[ "$(sha256_of "$2")" != "$3" ]]; then
		echo "the download of $1 has an unexpected checksum" >&2
		rm -f "$2"
		return 1
	fi
}

# install_nerd_font <FiraCode|JetBrainsMono|Hack>: downloads the release archive, checks it, and unpacks the .ttf files.
install_nerd_font() {
	local name="$1" sha dir tmp
	sha="$(nerd_font_sha256 "$name")" || { echo "unknown Nerd Font: $name" >&2; return 1; }
	dir="$(nerd_font_dir "$name")"
	# setup.sh (RUN_DIR) and vscode/install.sh (TMP_DIR) remove these folders on exit, also after Ctrl-C.
	tmp="$(mktemp -d "${RUN_DIR:-${TMP_DIR:-${TMPDIR:-/tmp}}}/nerd-font.XXXXXX")" || return 1
	if ! download_checked "https://github.com/ryanoasis/nerd-fonts/releases/download/$NERD_FONTS_VERSION/$name.tar.xz" "$tmp/font.tar.xz" "$sha"; then
		rm -rf "$tmp"
		return 1
	fi
	mkdir -p "$dir" && tar -xJf "$tmp/font.tar.xz" -C "$tmp" && cp "$tmp"/*.ttf "$dir/"
	local status=$?
	rm -rf "$tmp"
	[[ $status == 0 ]] || return 1
	if command -v fc-cache >/dev/null 2>&1; then fc-cache -f "$dir" >/dev/null 2>&1 || true; fi
}
