# Steps for Linux and macOS: developer tools, the asdf move, shell, git and the editor.

# shellcheck disable=SC2034 # setup.sh puts it on PATH
MISE_SHIMS="${XDG_DATA_HOME:-$HOME/.local/share}/mise/shims"
CARGO_TOOLS="cargo-update cargo-nextest cargo-deny cargo-insta"

step_devtools() {
	local failed=0
	link_file "$REPO_DIR/config/mise/config.toml" "${XDG_CONFIG_HOME:-$HOME/.config}/mise/config.toml"
	if has mise; then
		part mise_install
	else
		if [[ "$DRY_RUN" == 1 ]]; then
			info "[dry-run] mise is not installed yet, so its tools were not checked"
		else
			warn "mise is missing (the $([[ "$OS" == darwin ]] && echo brewfile || echo packages) step installs it)"; failed=1
		fi
	fi
	part rust_tools
	part python_tools
	part dotnet_tools
	part go_tools
	return $failed
}

# Only config/mise/config.toml counts here: asdf's .tool-versions files are left to the asdf-migrate step.
mise_install() {
	cd "$RUN_DIR" || return 1
	MISE_OVERRIDE_TOOL_VERSIONS_FILENAMES=none run mise install --yes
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
	installed="$(cargo install --list 2>/dev/null | awk '/^[^ ]/{print $1}')" || true
	for tool in $CARGO_TOOLS; do grep -qx "$tool" <<<"$installed" || missing+=("$tool"); done
	[[ ${#missing[@]} == 0 ]] && { info "ok: $CARGO_TOOLS"; return 0; }
	run cargo binstall -y "${missing[@]}"
}

python_tools() {
	has uv || install_uv || return 1
	if ! (cd "$RUN_DIR" && uv python find --managed-python --system) >/dev/null 2>&1; then run uv python install; fi
	if uv tool list 2>/dev/null | grep -q '^ruff '; then info "ok: ruff"; else run uv tool install ruff; fi
}

dotnet_tools() {
	# dotnet writes first-run files and a certificate the first time it runs, so a dry run does not call it.
	[[ "$DRY_RUN" == 1 ]] && { info "[dry-run] check dotnet-ef, csharpier and the development certificate"; return 0; }
	has dotnet || { warn "dotnet is missing (mise installs it)"; return 1; }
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

# Checks that mise, uv and rustup provide the tools asdf has, reinstalls asdf's cargo crates, then removes asdf after a typed yes.
step_asdf_migrate() {
	local asdf_dir="${ASDF_DATA_DIR:-$HOME/.asdf}"
	if ! has asdf && [[ ! -d "$asdf_dir" ]]; then
		info "asdf is not installed: nothing to move"
		return 0
	fi
	say "  asdf has:"
	[[ -f "$HOME/.tool-versions" ]] && sed 's/^/    /' "$HOME/.tool-versions"
	local crates="" crate
	# asdf's Rust keeps cargo-installed crates in its own CARGO_HOME; .crates.toml maps each crate to its binaries.
	for crate in $(cat "$asdf_dir"/installs/rust/*/.crates.toml 2>/dev/null | sed -n 's/^"\([^ ]*\) .*/\1/p' | sort -u); do
		crates+="$crate "
	done
	[[ -n "$crates" ]] && info "crates installed with asdf's cargo: $crates"
	local missing=() tool installed
	has mise || missing+=(mise)
	outside_asdf rustup || missing+=(rustup)
	for tool in $(asdf_tool_commands); do replaced_outside_asdf "$tool" || missing+=("$tool"); done
	installed="$(cargo install --list 2>/dev/null | awk '/^[^ ]/{print $1}')" || true
	for crate in $crates; do
		grep -qx "$crate" <<<"$installed" || run cargo binstall -y "$crate" || missing+=("$crate")
	done
	if [[ ${#missing[@]} -gt 0 && "$DRY_RUN" != 1 ]]; then
		warn "not removing asdf yet; these are still missing outside asdf: ${missing[*]} (run the devtools step first)"
		return 1
	fi
	if has mise; then
		say "  The versions mise uses now:"
		(cd "$RUN_DIR" && MISE_OVERRIDE_TOOL_VERSIONS_FILENAMES=none mise ls --current 2>/dev/null | sed 's/^/    /') || true
	fi
	has rustc && info "rust: $(rustc --version)"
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

outside_asdf() {
	local path
	path="$(command -v "$1" 2>/dev/null)" || return 1
	[[ "$path" != "${ASDF_DATA_DIR:-$HOME/.asdf}"/* ]]
}

# replaced_outside_asdf <command>: mise or uv must provide it, because macOS has /usr/bin/java and python3 stubs.
replaced_outside_asdf() {
	case "$1" in
		node | pnpm | dotnet | go | java) has mise && (cd "$RUN_DIR" && MISE_OVERRIDE_TOOL_VERSIONS_FILENAMES=none mise which "$1") >/dev/null 2>&1 ;;
		python3) has uv && (cd "$RUN_DIR" && uv python find --managed-python --system) >/dev/null 2>&1 ;;
		*) outside_asdf "$1" ;;
	esac
}

# The command each tool in ~/.tool-versions provides. Ruby is left out on purpose: nothing needs it.
asdf_tool_commands() {
	[[ -f "$HOME/.tool-versions" ]] || return 0
	local tool rest
	while read -r tool rest; do
		case "$tool" in
			nodejs) echo node ;;
			dotnet | dotnet-core) echo dotnet ;;
			golang | go) echo go ;;
			python) echo python3 ;;
			java | pnpm) echo "$tool" ;;
			ruby | rust | '' | \#*) ;;
			*) warn "asdf's $tool is not checked: install it another way first if you still use it" ;;
		esac
	done < "$HOME/.tool-versions"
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
