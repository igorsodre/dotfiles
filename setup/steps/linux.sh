# Linux steps: system settings, package repositories and packages.

step_system() {
	sudo_timeout
	case "$PACKAGE_MANAGER" in
		pacman) pacman_options; as_root pacman -Syu --noconfirm; aur_helper_bootstrap ;;
		apt) apt_repositories ;;
		dnf) rpm_repositories /etc/yum.repos.d ;;
		zypper) rpm_repositories /etc/zypp/repos.d ;;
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
	if ! compgen -G '/var/lib/apt/lists/*_Packages' >/dev/null; then as_root apt-get update; fi
	install_native curl ca-certificates gpg
	[[ -d /etc/apt/keyrings ]] || as_root install -d -m 0755 /etc/apt/keyrings
	apt_key https://packages.microsoft.com/keys/microsoft.asc /etc/apt/keyrings/microsoft.asc
	apt_source vscode https://packages.microsoft.com/repos/code <<'SRC'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64 arm64 armhf
Signed-By: /etc/apt/keyrings/microsoft.asc
SRC
	apt_key https://brave-browser-apt-release.s3.brave.com/brave-browser-archive-keyring.gpg /etc/apt/keyrings/brave-browser.gpg
	apt_source brave-browser https://brave-browser-apt-release.s3.brave.com <<'SRC'
Types: deb
URIs: https://brave-browser-apt-release.s3.brave.com/
Suites: stable
Components: main
Signed-By: /etc/apt/keyrings/brave-browser.gpg
SRC
	apt_key https://packages.mozilla.org/apt/repo-signing-key.gpg /etc/apt/keyrings/packages.mozilla.org.asc
	mozilla_key_check /etc/apt/keyrings/packages.mozilla.org.asc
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

# apt_file_enables <file> <regex>: true when an entry not marked Enabled: no (or false, off, 0) has a line matching regex.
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

apt_key() {
	local url="$1" target="$2"
	if [[ -s "$target" ]]; then info "ok: $target"; return 0; fi
	download "$url" "$RUN_DIR/key"
	as_root install -m 644 "$RUN_DIR/key" "$target"
}

mozilla_key_check() {
	has gpg || { info "gpg is missing, so the Mozilla key fingerprint was not checked"; return 0; }
	[[ "$DRY_RUN" == 1 ]] && return 0
	[[ -d "$RUN_DIR/gnupg" ]] || mkdir -m 700 "$RUN_DIR/gnupg"
	GNUPGHOME="$RUN_DIR/gnupg" gpg --batch --show-keys --with-colons "$1" 2>/dev/null | grep -q '^fpr:*35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3:' && return 0
	warn "the Mozilla signing key at $1 has an unexpected fingerprint; removing it"
	as_root rm -f "$1"
	return 1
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
	if [[ "$WITH_TUXEDO" == 1 ]]; then groups="$groups tuxedo"; note_reboot "the TUXEDO drivers"; fi
	info "groups: base $groups"
	local cells=() cell
	while IFS= read -r cell; do cells+=("$cell"); done < <(packages_for base)
	part install_cells "${cells[@]}"
	part flathub_remote
	cells=()
	while IFS= read -r cell; do cells+=("$cell"); done < <(packages_for $groups)
	part install_cells "${cells[@]}"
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
	run mkdir -p "$HOME/.local/bin"
	download "https://github.com/mikefarah/yq/releases/download/$YQ_VERSION/yq_linux_$arch" "$RUN_DIR/yq"
	[[ "$DRY_RUN" == 1 ]] && return 0
	if [[ "$(sha256_of "$RUN_DIR/yq")" != "$(yq_sha256 "$arch")" ]]; then warn "the yq download has an unexpected checksum"; return 1; fi
	install -m 755 "$RUN_DIR/yq" "$HOME/.local/bin/yq"
}

# sha256 of each binary in the yq release, from the GitHub release assets.
yq_sha256() {
	case "$1" in
		amd64) echo 8e34fc298390875de416e6a4afcb8cabeceb25d9aa8506c1a2f9353cf702ea5f ;;
		arm64) echo 189088da0c6429ec5178dfaab1a114805f6cab0b61b165ab236efedf1d57a71b ;;
	esac
}

# rate-mirrors is not packaged for apt; its release is a static binary, and zsh/apt-mirror.py has its own speed test without it.
install_rate_mirrors() {
	if has rate-mirrors; then info "ok: rate-mirrors"; return 0; fi
	local arch version=v0.36.0
	case "$(machine_arch)" in x64) arch=x86_64 ;; arm64) arch=aarch64 ;; *) warn "no rate-mirrors build for $(uname -m)"; return 1 ;; esac
	local name="rate-mirrors-$version-$arch-unknown-linux-musl"
	run mkdir -p "$HOME/.local/bin"
	download "https://github.com/westandskif/rate-mirrors/releases/download/$version/$name.tar.gz" "$RUN_DIR/rate-mirrors.tar.gz"
	[[ "$DRY_RUN" == 1 ]] && return 0
	if [[ "$(sha256_of "$RUN_DIR/rate-mirrors.tar.gz")" != "$(rate_mirrors_sha256 "$arch")" ]]; then
		warn "the rate-mirrors download has an unexpected checksum"
		return 1
	fi
	tar -xzf "$RUN_DIR/rate-mirrors.tar.gz" -C "$RUN_DIR" "$name/rate_mirrors"
	install -m 755 "$RUN_DIR/$name/rate_mirrors" "$HOME/.local/bin/rate-mirrors"
}

# sha256 of each rate-mirrors v0.36.0 archive, from the GitHub release assets.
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
	native_installed rustup && { info "ok: rustup"; return 0; }
	as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y rustup
}

# Ubuntu names the Compose v2 package docker-compose-v2; Debian calls it docker-compose.
apt_docker_compose() {
	if apt-cache show docker-compose-v2 >/dev/null 2>&1; then install_native docker-compose-v2; else install_native docker-compose; fi
}

woeusb_hint() {
	has woeusb && { info "ok: woeusb"; return 0; }
	note_manual "WoeUSB-ng has no package on this system: install it with pipx install WoeUSB-ng (it needs wxPython), see https://github.com/WoeUSB/WoeUSB-ng#installation"
}

tuxedo_hint() {
	note_manual "TUXEDO drivers: add TUXEDO's repository for this system (https://www.tuxedocomputers.com/en/Add-TUXEDO-software-package-sources.tuxedo), then install tuxedo-control-center and tuxedo-drivers"
}

step_services() {
	local status=0 failed=0
	if ! has systemctl || [[ ! -d /run/systemd/system ]]; then
		info "systemd is not running here, so services were not enabled"
		return 0
	fi
	if has docker; then
		as_root systemctl enable --now docker.socket || status=1
		in_group docker || { as_root usermod -aG docker "$USER" && note_relogin "the docker group (docker without sudo)"; }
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
