# Linux steps: system settings, package repositories and packages.

step_system() {
	sudo_timeout
	case "$PACKAGE_MANAGER" in
		pacman) pacman_options; pacman_albert_repo && arch_keyrings && as_root pacman -Su --noconfirm && aur_helper_bootstrap ;;
		apt)
			as_root apt-get update || return
			as_root env DEBIAN_FRONTEND=noninteractive apt-get upgrade --with-new-pkgs -y || return
			apt_repositories
			;;
		dnf) as_root dnf upgrade -y --refresh && rpm_repositories /etc/yum.repos.d ;;
		zypper) zypper_upgrade && rpm_repositories /etc/zypp/repos.d ;;
		*) warn "no supported package manager (pacman, apt, dnf or zypper)"; return 1 ;;
	esac
}

sudo_timeout() {
	local file=/etc/sudoers.d/10-dotfiles-timeout line="Defaults:$USER timestamp_timeout=560" visudo
	if [[ "$(id -u)" != 0 ]] && [[ "$(as_root cat "$file" 2>/dev/null)" == "$line" ]]; then info "ok: $file"; return 0; fi
	printf '%s\n' "$line" > "$RUN_DIR/sudoers"
	# Debian keeps visudo in /usr/sbin, which is not on a normal user's PATH.
	visudo="$(command -v visudo || echo /usr/sbin/visudo)"
	if [[ -x "$visudo" ]] && ! "$visudo" -cqf "$RUN_DIR/sudoers"; then
		warn "the sudoers line did not pass visudo, so it was not installed"
		return 1
	fi
	put_root_file "$file" 440 < "$RUN_DIR/sudoers"
}

# An install from an older ISO can have keyrings too old to check today's package signatures, which fails the upgrade.
arch_keyrings() {
	local keyrings=(archlinux-keyring)
	native_installed endeavouros-keyring && keyrings+=(endeavouros-keyring)
	as_root pacman -Sy --needed --noconfirm "${keyrings[@]}"
}

# The AUR's albert builds from source and fails against current Qt; its author's repository has a signed build.
pacman_albert_repo() {
	local conf=/etc/pacman.conf name=home_manuelschneid3r_Arch
	is_desktop || return 0
	if grep -q "^\[$name\]" "$conf"; then info "ok: the $name repository"; return 0; fi
	download "$ALBERT_REPO/Arch/x86_64/$name.key" "$RUN_DIR/albert.key" || return
	if [[ "$DRY_RUN" != 1 ]] && ! key_fingerprints_ok "$RUN_DIR/albert.key" "$ALBERT_KEY"; then
		warn "the key from $ALBERT_REPO has an unexpected fingerprint, so its repository was not added"
		return 1
	fi
	# Signing a key needs pacman's local key, which an install creates and some images (Arch's Docker image) leave out.
	if [[ "$DRY_RUN" != 1 ]] && [[ -z "$(as_root_read pacman-key --list-secret 2>/dev/null)" ]]; then as_root pacman-key --init || return; fi
	as_root pacman-key --add "$RUN_DIR/albert.key" && as_root pacman-key --lsign-key "$ALBERT_KEY" || return
	printf '\n[%s]\nServer = %s/Arch/$arch\n' "$name" "$ALBERT_REPO" | as_root tee -a "$conf" >/dev/null
}

# Tumbleweed and Slowroll are upgraded with dist-upgrade; Leap with update.
zypper_upgrade() {
	as_root zypper --non-interactive refresh || return
	case "$(os_release_field ID)" in
		opensuse-tumbleweed | opensuse-slowroll) as_root zypper --non-interactive dist-upgrade ;;
		*) as_root zypper --non-interactive update ;;
	esac
}

pacman_options() {
	local conf=/etc/pacman.conf
	grep -q '^Color' "$conf" || as_root sed -i 's/^#Color$/Color/' "$conf"
	grep -q '^ILoveCandy' "$conf" || as_root sed -i '/^Color$/a ILoveCandy' "$conf"
	grep -q '^ParallelDownloads' "$conf" || as_root sed -i 's/^#ParallelDownloads.*/ParallelDownloads = 5/' "$conf"
	info "pacman options: $(grep -E '^(Color|ILoveCandy|ParallelDownloads)' "$conf" | tr '\n' ' ')"
}

# EndeavourOS ships yay in its repo; plain Arch needs it built from the AUR.
aur_helper_bootstrap() {
	if aur_helper >/dev/null; then info "ok: $(aur_helper)"; return 0; fi
	if pacman -Si yay >/dev/null 2>&1; then
		as_root pacman -S --needed --noconfirm yay
		return
	fi
	as_root pacman -S --needed --noconfirm git base-devel
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] build yay-bin from the AUR"; return 0; fi
	run rm -rf "$RUN_DIR/yay-bin"
	run git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$RUN_DIR/yay-bin"
	(cd "$RUN_DIR/yay-bin" && run makepkg -si --noconfirm)
}

apt_repositories() {
	install_native curl ca-certificates gpg
	[[ -d /etc/apt/keyrings ]] || as_root install -d -m 0755 /etc/apt/keyrings
	apt_key https://packages.microsoft.com/keys/microsoft.asc /etc/apt/keyrings/microsoft.asc BC528686B50D79E339D3721CEB3E94ADBE1229CF
	apt_source vscode https://packages.microsoft.com/repos/code <<'SRC'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64 arm64 armhf
Signed-By: /etc/apt/keyrings/microsoft.asc
SRC
	apt_key https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg /etc/apt/keyrings/brave-browser.gpg \
		DBF1A116C220B8C7164F98230686B78420038257 47D32A74E9A9E013A4B4926C68D513D36A73CD96 B2A3DCA350E67256740DF904DE4EC67BE4B0DCA0
	apt_source brave-browser https://brave-browser-apt-release.s3.brave.com <<'SRC'
Types: deb
URIs: https://brave-browser-apt-release.s3.brave.com/
Suites: stable
Components: main
Signed-By: /etc/apt/keyrings/brave-browser.gpg
SRC
	apt_key https://packages.mozilla.org/apt/repo-signing-key.gpg /etc/apt/keyrings/packages.mozilla.org.asc 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3
	apt_source mozilla https://packages.mozilla.org/apt <<'SRC'
Types: deb
URIs: https://packages.mozilla.org/apt
Suites: mozilla
Components: main
Signed-By: /etc/apt/keyrings/packages.mozilla.org.asc
SRC
	# Ubuntu's own firefox package only installs the snap, so Mozilla's repository has to win.
	put_root_file /etc/apt/preferences.d/mozilla <<'SRC'
Package: *
Pin: origin packages.mozilla.org
Pin-Priority: 1000
SRC
	as_root apt-get update
}

# apt_source <name> <uri>: writes stdin to sources.list.d/<name>.sources, unless another enabled source file uses that URI (apt rejects two keys for one URI).
apt_source() {
	local target="/etc/apt/sources.list.d/$1.sources" file other=""
	for file in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
		[[ -f "$file" && "$file" != "$target" ]] || continue
		if apt_file_enables "$file" "^[^#]*${2//./\\.}/?([[:space:]]|$)"; then other="$file"; break; fi
	done
	if [[ -z "$other" ]]; then put_root_file "$target"; return; fi
	cat > /dev/null
	info "ok: $other already lists $2"
	if [[ -e "$target" ]]; then as_root rm -f "$target"; fi
}

# apt_file_enables <file> <regex>: true when an entry not marked Enabled: no (or false, off, 0; zsh/apt-mirror.py uses the same values) has a line matching regex.
# deb822 entries are separated by blank lines, and a one-line .list file is one entry per line.
apt_file_enables() {
	RE="$2" awk 'BEGIN { RS = "" }
		{
			n = split($0, line, "\n"); hit = 0; off = 0
			for (i = 1; i <= n; i++) {
				if (line[i] ~ ENVIRON["RE"]) hit = 1
				if (tolower(line[i]) ~ /^enabled:[ \t]*(no|false|off|without|disable|0)([ \t\r]|$)/) off = 1
			}
			if (hit && !off) found = 1
		}
		END { exit !found }' "$1"
}

# apt_key <url> <target> <fingerprint...>: installs the key file only when each primary key in it is one of the fingerprints.
# The fingerprints are the vendors' published ones; Brave's are the keys in its brave-core.asc.
apt_key() {
	local url="$1" target="$2"
	shift 2
	if [[ -s "$target" ]]; then
		# Without gpg (a dry run on a new machine) the installed key cannot be checked.
		if ! has gpg || key_fingerprints_ok "$target" "$@"; then info "ok: $target"; return 0; fi
		warn "$target has an unexpected fingerprint, so it is downloaded again"
	fi
	download "$url" "$RUN_DIR/key"
	[[ "$DRY_RUN" == 1 ]] && return 0
	key_fingerprints_ok "$RUN_DIR/key" "$@" || { warn "the key from $url has an unexpected fingerprint, so it was not installed"; return 1; }
	as_root install -m 644 "$RUN_DIR/key" "$target"
}

key_fingerprints_ok() {
	local file="$1" fpr found=0
	shift
	[[ -d "$RUN_DIR/gnupg" ]] || mkdir -m 700 "$RUN_DIR/gnupg"
	for fpr in $(GNUPGHOME="$RUN_DIR/gnupg" gpg --batch --show-keys --with-colons "$file" 2>/dev/null | awk -F: '$1 == "pub" { p = 1; next } $1 == "fpr" && p { print $10; p = 0 }'); do
		[[ " $* " == *" $fpr "* ]] || return 1
		found=1
	done
	[[ $found == 1 ]]
}

rpm_repositories() {
	local dir="$1"
	as_root rpm --import https://packages.microsoft.com/keys/microsoft.asc
	rpm_repo_file "$dir/vscode.repo" <<'SRC'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
SRC
	as_root rpm --import https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
	rpm_repo_file "$dir/brave-browser.repo" <<'SRC'
[brave-browser]
name=Brave Browser
baseurl=https://brave-browser-rpm-release.s3.brave.com/$basearch
enabled=1
autorefresh=1
type=rpm-md
gpgcheck=1
gpgkey=https://brave-browser-rpm-release.s3.brave.com/brave-core.asc
SRC
	if [[ "$PACKAGE_MANAGER" == zypper ]]; then as_root zypper --non-interactive --gpg-auto-import-keys refresh; fi
}

# zypper rewrites the .repo files it reads, so on openSUSE an existing file is kept as zypper left it.
rpm_repo_file() {
	if [[ "$PACKAGE_MANAGER" == zypper && -f "$1" ]]; then
		cat > /dev/null
		info "ok: $1"
		return 0
	fi
	put_root_file "$1"
}

step_packages() {
	local groups="dev" failed=0
	if is_desktop; then groups="$groups desktop"; fi
	if is_plasma; then groups="$groups kde"; fi
	if [[ "$WITH_TUXEDO" == 1 ]]; then
		groups="$groups tuxedo"
	elif [[ "$WITH_TUXEDO" == auto ]] && tuxedo_hardware; then
		info "this is a TUXEDO laptop, so its drivers are included (--no-tuxedo skips them)"
		groups="$groups tuxedo"
	fi
	if [[ "$WITH_WORK" == 1 ]]; then groups="$groups work"; fi
	if [[ "$WITH_SNAP" == 1 ]]; then groups="$groups snap"; fi
	info "groups: base $groups"
	local cells=() cell
	while IFS= read -r cell; do cells+=("$cell"); done < <(packages_for base)
	part install_cells "${cells[@]}"
	part flathub_remote
	cells=()
	while IFS= read -r cell; do cells+=("$cell"); done < <(packages_for $groups)
	part install_cells "${cells[@]}"
	cells=()
	while IFS= read -r cell; do cells+=("$cell"); done < <(packages_for remove)
	part remove_cells "${cells[@]}"
	return $failed
}

is_desktop() { [[ -n "${XDG_CURRENT_DESKTOP:-}${WAYLAND_DISPLAY:-}${DISPLAY:-}" || "$FORCE_DESKTOP" == 1 ]]; }
is_plasma() { [[ "${XDG_CURRENT_DESKTOP:-}" == *KDE* || "${FORCE_PLASMA:-0}" == 1 ]] || has plasmashell; }

flathub_remote() {
	has flatpak || return 0
	if flatpak remotes --user 2>/dev/null | grep -q '^flathub'; then info "ok: flathub"; return 0; fi
	run flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
}

# Fallbacks named by fn: cells in packages.txt.
install_mise() {
	has mise && { info "ok: mise"; return 0; }
	run sh -c 'curl -fsSL https://mise.run | MISE_INSTALL_PATH="$HOME/.local/bin/mise" sh'
}

# Anthropic's native installer puts claude in ~/.local/bin and keeps it updated.
install_claude_code() {
	has claude && { info "ok: claude"; return 0; }
	run sh -c 'curl -fsSL https://claude.ai/install.sh | bash'
}

install_uv() {
	has uv && { info "ok: uv"; return 0; }
	run sh -c 'curl -LsSf https://astral.sh/uv/install.sh | env UV_NO_MODIFY_PATH=1 sh'
}

install_rustup() {
	has rustup && { info "ok: rustup"; return 0; }
	run sh -c "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --default-toolchain none"
}

YQ_VERSION=v4.54.1
install_yq() {
	if yq --version 2>/dev/null | grep -q mikefarah; then info "ok: yq"; return 0; fi
	local arch
	case "$(machine_arch)" in x64) arch=amd64 ;; arm64) arch=arm64 ;; *) warn "no yq build for $(uname -m)"; return 1 ;; esac
	[[ "$DRY_RUN" == 1 ]] && { info "[dry-run] install yq $YQ_VERSION from its GitHub release"; return 0; }
	run mkdir -p "$HOME/.local/bin"
	download_checked "https://github.com/mikefarah/yq/releases/download/$YQ_VERSION/yq_linux_$arch" "$RUN_DIR/yq" "$(yq_sha256 "$arch")" || return 1
	run install -m 755 "$RUN_DIR/yq" "$HOME/.local/bin/yq"
}

# sha256 of each binary in the yq release, from the GitHub release assets.
yq_sha256() {
	case "$1" in
		amd64) echo 8e34fc298390875de416e6a4afcb8cabeceb25d9aa8506c1a2f9353cf702ea5f ;;
		arm64) echo 189088da0c6429ec5178dfaab1a114805f6cab0b61b165ab236efedf1d57a71b ;;
	esac
}

RATE_MIRRORS_VERSION=v0.36.0
# rate-mirrors is not packaged for apt; its release is a static binary, and zsh/apt-mirror.py has its own speed test without it.
install_rate_mirrors() {
	if has rate-mirrors; then info "ok: rate-mirrors"; return 0; fi
	local arch version="$RATE_MIRRORS_VERSION"
	case "$(machine_arch)" in x64) arch=x86_64 ;; arm64) arch=aarch64 ;; *) warn "no rate-mirrors build for $(uname -m)"; return 1 ;; esac
	local name="rate-mirrors-$version-$arch-unknown-linux-musl"
	[[ "$DRY_RUN" == 1 ]] && { info "[dry-run] install rate-mirrors $version from its GitHub release"; return 0; }
	run mkdir -p "$HOME/.local/bin"
	download_checked "https://github.com/westandskif/rate-mirrors/releases/download/$version/$name.tar.gz" "$RUN_DIR/rate-mirrors.tar.gz" "$(rate_mirrors_sha256 "$arch")" || return 1
	run tar -xzf "$RUN_DIR/rate-mirrors.tar.gz" -C "$RUN_DIR" "$name/rate_mirrors"
	run install -m 755 "$RUN_DIR/$name/rate_mirrors" "$HOME/.local/bin/rate-mirrors"
}

# sha256 of each archive in this rate-mirrors release, from the GitHub release assets.
rate_mirrors_sha256() {
	case "$1" in
		x86_64) echo a5773ac31c0096047ae507b7b9270ca46b6be596dfe95dbc71f80bb471063caa ;;
		aarch64) echo 7a9a627a6ce04eac6143d3c1268f3f777accd2c5174de3cef53048dbc7718a5a ;;
	esac
}

install_nerd_fonts() {
	local name status=0
	for name in FiraCode JetBrainsMono Hack; do
		if ls "$(nerd_font_dir "$name")"/*.ttf >/dev/null 2>&1; then info "ok: $name Nerd Font"; continue; fi
		if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] install the $name Nerd Font"; continue; fi
		if install_nerd_font "$name"; then info "installed the $name Nerd Font"; else status=1; fi
	done
	return $status
}

# rustup conflicts with Ubuntu's Rust packages (rustc, cargo, rustfmt and others), so this is the one setup.sh apt install allowed to remove packages.
apt_rustup() {
	{ native_installed rustup || has rustup; } && { info "ok: rustup"; return 0; }
	# Debian 12 and Ubuntu 22.04 have no rustup package.
	if ! apt_has rustup; then
		install_rustup || return
		if native_installed rustc || native_installed cargo; then
			note_manual "rustup is installed next to the distro's Rust; remove that one with: sudo apt-get remove rustc cargo"
		fi
		return 0
	fi
	as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y rustup
}

# podman-docker conflicts with docker.io, and docker-buildx needs docker.io, so a machine with podman-docker keeps Podman.
apt_docker() {
	if native_installed docker-desktop; then info "ok: Docker Desktop, which brings its own Compose and buildx"; return 0; fi
	if native_installed podman-docker; then
		note_manual "podman-docker is installed, so Docker was not: remove podman-docker (sudo apt-get remove podman-docker) and run ./setup.sh --only packages,services for Docker"
		return 0
	fi
	# Ubuntu names the Compose v2 package docker-compose-v2; Debian 13 calls it docker-compose. Debian 12 has Compose v1 and no buildx.
	local packages=(docker.io) name
	for name in docker-compose-v2 docker-compose; do
		if apt_has "$name"; then packages+=("$name"); break; fi
	done
	if apt_has docker-buildx; then packages+=(docker-buildx); else info "this release has no docker-buildx package"; fi
	install_native "${packages[@]}"
}

# TUXEDO OS and Linux Mint pin snapd to a negative priority in /etc/apt/preferences.d, which makes it uninstallable.
apt_snapd() {
	native_installed snapd && { info "ok: snapd"; return 0; }
	local file
	for file in /etc/apt/preferences.d/*; do
		[[ -f "$file" ]] || continue
		if awk 'BEGIN { RS = "" } /(^|\n)Package:[^\n]*snapd/ && /Pin-Priority:[ \t]*-/ { found = 1 } END { exit !found }' "$file"; then
			info "$file blocks snapd, so it is removed (--snap)"
			as_root rm -f "$file"
		fi
	done
	install_native snapd
}

# apt-fast is only in its Launchpad PPA. Its package is one script for every release, so Debian and releases the PPA
# does not build for use the noble build.
apt_fast() {
	native_installed apt-fast && { info "ok: apt-fast"; return 0; }
	local ppa=https://ppa.launchpadcontent.net/apt-fast/stable/ubuntu suite
	suite="$(os_release_field UBUNTU_CODENAME)"
	if [[ -z "$suite" ]] || ! curl -fsSI -m 20 "$ppa/dists/$suite/InRelease" >/dev/null 2>&1; then suite=noble; fi
	[[ -d /etc/apt/keyrings ]] || as_root install -d -m 0755 /etc/apt/keyrings
	apt_key "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0xBC5934FD3DEBD4DAEA544F791E2824A7F22B44BD" \
		/etc/apt/keyrings/apt-fast.asc BC5934FD3DEBD4DAEA544F791E2824A7F22B44BD || return
	apt_source apt-fast "$ppa" <<SRC
Types: deb
URIs: $ppa/
Suites: $suite
Components: main
Signed-By: /etc/apt/keyrings/apt-fast.asc
SRC
	as_root apt-get update && as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y apt-fast
}

# apt_has <package>: true when apt can install the package. apt-cache show also succeeds for a name with no candidate.
apt_has() {
	# grep -q would stop reading early, and under pipefail apt-cache's SIGPIPE then fails the pipe.
	apt-cache show --no-all-versions "$1" 2>/dev/null | grep '^Package:' >/dev/null
}

woeusb_hint() {
	has woeusb && { info "ok: woeusb"; return 0; }
	note_manual "WoeUSB-ng has no package on this system: install it with pipx install WoeUSB-ng (it needs wxPython), see https://github.com/WoeUSB/WoeUSB-ng#installation"
}

# No distro and no Flathub has Albert; its author publishes it in his openSUSE Build Service repository.
ALBERT_REPO=https://download.opensuse.org/repositories/home:/manuelschneid3r
ALBERT_KEY=A4B83CD05FDF5C5178482D4A1488EB46E192A257

albert_repo_dist() {
	local id version
	id="$(os_release_field ID)"
	version="$(os_release_field VERSION_ID)"
	case "$PACKAGE_MANAGER:$id" in
		apt:debian) echo "Debian_$version" ;;
		apt:ubuntu) echo "xUbuntu_$version" ;;
		apt:*)
			case "$(os_release_field UBUNTU_CODENAME)" in
				noble) echo xUbuntu_24.04 ;;
				oracular) echo xUbuntu_24.10 ;;
				plucky) echo xUbuntu_25.04 ;;
				questing) echo xUbuntu_25.10 ;;
				resolute) echo xUbuntu_26.04 ;;
				*) return 1 ;;
			esac
			;;
		dnf:fedora) echo "Fedora_$version" ;;
		zypper:opensuse-tumbleweed) echo openSUSE_Tumbleweed ;;
		zypper:opensuse-slowroll) echo openSUSE_Slowroll ;;
		*) return 1 ;;
	esac
}

install_albert() {
	native_installed albert && { info "ok: albert"; return 0; }
	local dist url
	if [[ "$PACKAGE_MANAGER" == pacman ]]; then
		native_install albert && return 0
		# The repository's database can list another size than the file it serves, which pacman -S refuses; -U still checks the signature.
		url="$(pacman -Sp --print-format '%r %l' albert 2>/dev/null | awk '$1 == "home_manuelschneid3r_Arch" { print $2 }')"
		[[ -n "$url" ]] || { warn "could not install albert"; return 1; }
		info "albert did not install from its repository, so its signed package is installed with pacman -U"
		as_root pacman -U --noconfirm "$url"
		return
	fi
	if ! dist="$(albert_repo_dist)" || ! curl -fsSI -m 20 "$ALBERT_REPO/$dist/" >/dev/null 2>&1; then
		note_manual "Albert: its repository has no build for this system; see https://albertlauncher.github.io/installing/"
		return 0
	fi
	url="$ALBERT_REPO/$dist"
	case "$PACKAGE_MANAGER" in
		apt)
			[[ -d /etc/apt/keyrings ]] || as_root install -d -m 0755 /etc/apt/keyrings
			apt_key "$url/Release.key" /etc/apt/keyrings/albert.asc "$ALBERT_KEY" || return
			apt_source albert "$url" <<SRC
Types: deb
URIs: $url/
Suites: /
Signed-By: /etc/apt/keyrings/albert.asc
SRC
			as_root apt-get update || return
			;;
		dnf | zypper)
			local dir=/etc/yum.repos.d
			[[ "$PACKAGE_MANAGER" == zypper ]] && dir=/etc/zypp/repos.d
			download "$url/home:manuelschneid3r.repo" "$RUN_DIR/albert.repo" || return
			if [[ "$DRY_RUN" != 1 ]]; then put_root_file "$dir/home_manuelschneid3r.repo" < "$RUN_DIR/albert.repo"; fi
			as_root rpm --import "$url/repodata/repomd.xml.key" || return
			;;
	esac
	install_native albert
}

plasma_wayland_session() {
	has plasmashell || { info "Plasma is not installed: no login session to set"; return 0; }
	if [[ "$PACKAGE_MANAGER" == apt ]]; then
		local name
		for name in plasma-session-wayland plasma-workspace-wayland; do
			if native_available "$name"; then install_native "$name" || return; break; fi
		done
	fi
	sddm_wayland_session
}

as_root_read() { if [[ "$(id -u)" == 0 ]]; then "$@"; else "$SUDO" "$@"; fi; }

# SDDM has no default session setting: it opens the session used last, which it keeps in its state file.
sddm_wayland_session() {
	local state=/var/lib/sddm/state.conf session="" file last
	[[ -d /var/lib/sddm ]] || { info "no SDDM: the login session is left as it is"; return 0; }
	for file in /usr/share/wayland-sessions/plasma.desktop /usr/share/wayland-sessions/plasmawayland.desktop; do
		[[ -f "$file" ]] && { session="$file"; break; }
	done
	[[ -n "$session" ]] || { warn "no Plasma Wayland session file in /usr/share/wayland-sessions"; return 1; }
	if [[ "$DRY_RUN" == 1 && "$(id -u)" != 0 ]] && ! "$SUDO" -n true 2>/dev/null; then
		info "dry run without root: SDDM's state file was not read"
		return 0
	fi
	last="$(as_root_read sed -n 's/^Session=//p' "$state" 2>/dev/null | tail -n 1)" || last=""
	if [[ -n "$last" && "$last" != */xsessions/* ]]; then info "ok: SDDM opens $last"; return 0; fi
	info "SDDM opens the Plasma Wayland session from the next login"
	if as_root_read grep -q '^Session=' "$state" 2>/dev/null; then
		as_root sed -i "s#^Session=.*#Session=$session#" "$state"
	elif as_root_read grep -q '^\[Last\]' "$state" 2>/dev/null; then
		as_root sed -i "/^\[Last\]/a Session=$session" "$state"
	else
		printf '[Last]\nSession=%s\n' "$session" | as_root tee -a "$state" >/dev/null
	fi
}

# The same firmware fields tuxedo-drivers checks in its tuxedo_compatibility_check module.
tuxedo_hardware() {
	local field
	for field in sys_vendor board_vendor chassis_vendor; do
		[[ "$(cat "${DMI_DIR:-/sys/class/dmi/id}/$field" 2>/dev/null)" == TUXEDO ]] && return 0
	done
	return 1
}

install_tuxedo() {
	if { native_installed tuxedo-drivers || native_installed tuxedo-drivers-dkms; } && { native_installed tuxedo-control-center || native_installed tuxedo-control-center-bin; }; then
		info "ok: the TUXEDO drivers and Control Center"
		return 0
	fi
	if [[ "$PACKAGE_MANAGER" == pacman ]]; then
		install_aur tuxedo-drivers-dkms tuxedo-control-center-bin || return
	elif native_available tuxedo-drivers; then
		install_native tuxedo-drivers tuxedo-control-center || return
	else
		note_manual "TUXEDO drivers: add TUXEDO's repository for this system (https://www.tuxedocomputers.com/en/Add-TUXEDO-software-package-sources.tuxedo), then run ./setup.sh --only packages again"
		return 0
	fi
	note_reboot "the TUXEDO drivers"
}

step_services() {
	local status=0 failed=0
	if ! has systemctl || [[ ! -d /run/systemd/system ]]; then
		info "systemd is not running here, so services were not enabled"
		return 0
	fi
	# Docker Desktop runs its engine in a VM, so it has no docker.socket.
	if has docker && ! native_installed podman-docker && systemctl cat docker.socket >/dev/null 2>&1; then
		as_root systemctl enable --now docker.socket || status=1
		in_group docker || { as_root usermod -aG docker "$USER" && note_relogin "the docker group (docker without sudo)"; }
	fi
	if [[ "$WITH_SNAP" == 1 ]] && has snap && systemctl cat snapd.socket >/dev/null 2>&1; then
		as_root systemctl enable --now snapd.socket || status=1
	fi
	if has virsh; then
		as_root systemctl enable --now libvirtd.socket || status=1
		in_group libvirt || { as_root usermod -aG libvirt "$USER" && note_relogin "the libvirt group (virt-manager without a password)"; }
		if virsh -c qemu:///system net-info default 2>/dev/null | grep -q '^Autostart: *yes'; then
			info "ok: the default VM network starts at boot"
		else
			as_root virsh -c qemu:///system net-autostart default || status=1
		fi
	fi
	if has bluetoothctl; then as_root systemctl enable --now bluetooth.service || status=1; fi
	part ssh_agent
	[[ $status == 0 && $failed == 0 ]]
}

in_group() { id -nG "$USER" | tr ' ' '\n' | grep -qx "$1"; }

# OpenSSH ships a user socket for ssh-agent. ksshaskpass keeps key passphrases in KWallet.
ssh_agent() {
	if systemctl --user cat ssh-agent.socket >/dev/null 2>&1; then
		systemctl --user is-enabled ssh-agent.socket >/dev/null 2>&1 || run systemctl --user enable --now ssh-agent.socket
		local askpass="" conf="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/ssh-agent.conf"
		has ksshaskpass && askpass="$(command -v ksshaskpass)"
		{
			echo 'SSH_AUTH_SOCK=${XDG_RUNTIME_DIR}/ssh-agent.socket'
			if [[ -n "$askpass" ]]; then echo "SSH_ASKPASS=$askpass"; echo 'SSH_ASKPASS_REQUIRE=prefer'; fi
		} > "$RUN_DIR/ssh-agent.conf"
		cmp -s "$RUN_DIR/ssh-agent.conf" "$conf" || note_relogin "the ssh-agent socket (SSH_AUTH_SOCK)"
		put_file "$conf" < "$RUN_DIR/ssh-agent.conf"
	else
		info "this system has no ssh-agent.socket user unit; keeping its own agent"
	fi
	ssh_config_add_keys
}

ssh_config_add_keys() {
	local config="$HOME/.ssh/config"
	if grep -qi '^ *AddKeysToAgent' "$config" 2>/dev/null; then info "ok: AddKeysToAgent in $config"; return 0; fi
	run mkdir -p "$HOME/.ssh"
	run chmod 700 "$HOME/.ssh"
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] add 'Host *  AddKeysToAgent yes' to $config"; return 0; fi
	printf '\nHost *\n  AddKeysToAgent yes\n' >> "$config"
	chmod 600 "$config"
	info "added AddKeysToAgent yes to $config"
}
