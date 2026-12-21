# Steps for Linux and macOS: developer tools, the asdf move, shell, git and the editor.

MISE_SHIMS="${XDG_DATA_HOME:-$HOME/.local/share}/mise/shims"
CARGO_TOOLS="cargo-update cargo-nextest cargo-deny cargo-insta"

step_devtools() {
	local status=0
	link_file "$REPO_DIR/config/mise/config.toml" "${XDG_CONFIG_HOME:-$HOME/.config}/mise/config.toml"
	if has mise; then
		run mise install --yes || status=1
	else
		warn "mise is missing (the packages step installs it)"; status=1
	fi
	rust_tools || status=1
	python_tools || status=1
	dotnet_tools || status=1
	go_tools || status=1
	return $status
}

rust_tools() {
	has rustup || install_rustup || return 1
	has rustup || [[ "$DRY_RUN" == 1 ]] || { warn "rustup is still missing"; return 1; }
	if ! rustup default 2>/dev/null | grep -q stable; then run rustup default stable; fi
	run rustup component add rust-analyzer clippy rustfmt rust-src
	if ! has cargo-binstall; then
		run sh -c 'curl -L --proto "=https" --tlsv1.2 -sSf https://raw.githubusercontent.com/cargo-bins/cargo-binstall/main/install-from-binstall-release.sh | bash'
	fi
	local tool missing=() installed
	installed="$(cargo install --list 2>/dev/null | awk '/^[^ ]/{print $1}')"
	for tool in $CARGO_TOOLS; do grep -qx "$tool" <<<"$installed" || missing+=("$tool"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $CARGO_TOOLS"; return 0; }
	run cargo binstall -y "${missing[@]}"
}

python_tools() {
	has uv || install_uv || return 1
	if ! uv python find >/dev/null 2>&1; then run uv python install; fi
	if uv tool list 2>/dev/null | grep -q '^ruff '; then info "ok: ruff"; else run uv tool install ruff; fi
}

dotnet_tools() {
	has dotnet || [[ "$DRY_RUN" == 1 ]] || { warn "dotnet is missing (mise installs it)"; return 1; }
	local tool list
	list="$(dotnet tool list -g 2>/dev/null || true)"
	for tool in dotnet-ef csharpier; do
		if grep -qi "^$tool " <<<"$list"; then info "ok: $tool"; else run dotnet tool install -g "$tool"; fi
	done
	if dotnet dev-certs https --check >/dev/null 2>&1; then
		info "ok: ASP.NET Core development certificate"
	else
		run dotnet dev-certs https
	fi
	note_manual "Trust the ASP.NET Core development certificate (asks for your password): dotnet dev-certs https --trust"
}

go_tools() {
	has go || [[ "$DRY_RUN" == 1 ]] || { warn "go is missing (mise installs it)"; return 1; }
	has gopls || run go install golang.org/x/tools/gopls@latest
	has dlv || run go install github.com/go-delve/delve/cmd/dlv@latest
	info "ok: gopls and dlv"
}

# Moves the tools asdf manages to mise and rustup, then removes asdf after a typed yes.
step_asdf_migrate() {
	local asdf_dir="${ASDF_DATA_DIR:-$HOME/.asdf}"
	if ! has asdf && [[ ! -d "$asdf_dir" ]]; then
		info "asdf is not installed: nothing to move"
		return 0
	fi
	say "  asdf has:"
	[[ -f "$HOME/.tool-versions" ]] && sed 's/^/    /' "$HOME/.tool-versions"
	local cargo_tools="" binary name
	# cargo-clippy, cargo-fmt and cargo-miri come with every Rust toolchain; the rest were installed with cargo.
	for binary in "$asdf_dir"/installs/rust/*/bin/cargo-*; do
		name="${binary##*/}"
		case "$name" in cargo-clippy | cargo-fmt | cargo-miri | 'cargo-*') continue ;; esac
		[[ " $cargo_tools " == *" $name "* ]] || cargo_tools+="$name "
	done
	[[ -n "$cargo_tools" ]] && info "cargo tools inside asdf's Rust: $cargo_tools"
	local missing=() tool
	has mise || missing+=(mise)
	has rustup && [[ "$(command -v rustup)" != "$asdf_dir"/* ]] || missing+=(rustup)
	for tool in $cargo_tools; do
		cargo install --list 2>/dev/null | grep -q "^$tool " || run cargo binstall -y "$tool" || missing+=("$tool")
	done
	if [[ ${#missing[@]} -gt 0 && "$DRY_RUN" != 1 ]]; then
		warn "not removing asdf yet; these are still missing outside asdf: ${missing[*]} (run the devtools step first)"
		return 1
	fi
	info "Ruby from asdf is not moved: lsd replaces colorls, the only thing that used it."
	say "  Removing asdf deletes $asdf_dir, the asdf package, and moves ~/.tool-versions to ~/.tool-versions.backup-$RUN_STAMP."
	if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] would ask before removing asdf"; return 0; fi
	ask_yes "Remove asdf now?" || { info "asdf kept"; return 0; }
	[[ -f "$HOME/.tool-versions" ]] && run mv "$HOME/.tool-versions" "$HOME/.tool-versions.backup-$RUN_STAMP"
	run rm -rf "$asdf_dir"
	case "$PACKAGE_MANAGER" in
		pacman) pacman -Qq asdf-vm >/dev/null 2>&1 && as_root pacman -Rns --noconfirm asdf-vm ;;
		brew) brew list asdf >/dev/null 2>&1 && run brew uninstall asdf ;;
	esac
	return 0
}

ZSH_CUSTOM_DIR="${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}"

step_shell() {
	if [[ -d "$HOME/.oh-my-zsh" ]]; then
		info "ok: oh-my-zsh"
	else
		run sh -c 'curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh | sh -s -- --unattended --keep-zshrc'
	fi
	git_checkout https://github.com/zsh-users/zsh-syntax-highlighting.git "$ZSH_CUSTOM_DIR/plugins/zsh-syntax-highlighting"
	git_checkout https://github.com/zsh-users/zsh-autosuggestions.git "$ZSH_CUSTOM_DIR/plugins/zsh-autosuggestions"
	git_checkout https://github.com/romkatv/powerlevel10k.git "$ZSH_CUSTOM_DIR/themes/powerlevel10k"
	link_file "$REPO_DIR/.zshrc" "$HOME/.zshrc"
	link_file "$REPO_DIR/.p10k.zsh" "$HOME/.p10k.zsh"
	link_file "$REPO_DIR/.bashrc" "$HOME/.bashrc"
	link_file "$REPO_DIR/.vimrc" "$HOME/.vimrc"
	link_file "$REPO_DIR/config/lsd" "${XDG_CONFIG_HOME:-$HOME/.config}/lsd"
	link_file "$REPO_DIR/f/Wallpapers" "$HOME/Pictures/Wallpapers"
	default_shell_zsh
}

# git_checkout <url> <dir>: clones, or fast-forwards an existing clone.
git_checkout() {
	if [[ -d "$2/.git" ]]; then
		run git -C "$2" pull --ff-only --quiet || warn "could not update $2"
	else
		run git clone --depth 1 --quiet "$1" "$2"
	fi
}

default_shell_zsh() {
	local zsh_path current
	zsh_path="$(command -v zsh)" || { warn "zsh is missing"; return 1; }
	if [[ "$OS" == darwin ]]; then
		current="$(dscl . -read "/Users/$USER" UserShell 2>/dev/null | awk '{print $2}')"
	else
		current="$(getent passwd "$USER" | cut -d: -f7)"
	fi
	if [[ "$current" == */zsh ]]; then info "ok: login shell is $current"; return 0; fi
	if [[ "$OS" == darwin ]]; then
		note_manual "Make zsh your login shell: chsh -s $zsh_path"
	else
		as_root usermod -s "$zsh_path" "$USER"
		note_relogin "zsh as your login shell"
	fi
}

step_git() {
	git config --global pull.rebase >/dev/null || run git config --global pull.rebase false
	git config --global init.defaultBranch >/dev/null || run git config --global init.defaultBranch main
	if has delta && ! git config --global core.pager >/dev/null; then
		run git config --global core.pager delta
		run git config --global interactive.diffFilter "delta --color-only"
		run git config --global delta.navigate true
		run git config --global merge.conflictStyle zdiff3
	fi
	local key
	for key in user.name user.email; do
		git config --global "$key" >/dev/null && continue
		note_manual "Set your git identity: git config --global $key \"...\""
	done
	info "git: $(git config --global user.name 2>/dev/null || echo 'no name') <$(git config --global user.email >/dev/null 2>&1 && echo set || echo 'no email')>"
}

step_editor() {
	run "$REPO_DIR/vscode/install.sh"
}
