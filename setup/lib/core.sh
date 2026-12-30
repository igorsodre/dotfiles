# Step runner, logging and helpers for setup.sh. Written for bash 3.2, because that is the bash a new Mac has.

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
RUN_STAMP="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="$STATE_DIR/setup-$RUN_STAMP.log"
RUN_DIR=""
DRY_RUN=0
SUDO=sudo
STEP_RESULTS=()

say() { printf '%s\n' "$*"; }
info() { printf '  %s\n' "$*"; }
warn() { printf '  ! %s\n' "$*" >&2; }

# run <command...>: runs it, or only prints it with --dry-run. Use it for everything that changes the machine.
run() {
	if [[ "$DRY_RUN" == 1 ]]; then
		printf '  [dry-run] %s\n' "$*" >&2
		return 0
	fi
	printf '  + %s\n' "$*" >&2
	"$@"
}

as_root() {
	if [[ "$(id -u)" == 0 ]]; then run "$@"; else run "$SUDO" "$@"; fi
}

# Lines for the end of the run. Steps run in subshells, so they go through files.
# A dry run changes nothing, so it needs no re-login.
note_relogin() { [[ "${DRY_RUN:-0}" == 1 ]] || printf '%s\n' "$*" >> "$RUN_DIR/relogin"; }
note_reboot() { printf '%s\n' "$*" >> "$RUN_DIR/reboot"; }
note_manual() { printf '%s\n' "$*" >> "$RUN_DIR/manual"; }

# link_file <source> <target>: points target at source. A real file already at target is moved to <target>.backup-<time>.
link_file() {
	local source="$1" target="$2"
	if [[ -L "$target" && "$(readlink "$target")" == "$source" ]]; then
		info "ok: $target"
		return 0
	fi
	if [[ -L "$target" ]]; then
		run rm -f "$target"
	elif [[ -e "$target" ]]; then
		run mv "$target" "$target.backup-$RUN_STAMP"
	fi
	run mkdir -p "$(dirname "$target")"
	run ln -s "$source" "$target"
}

# ask_yes <question>: true only when the person types "yes".
ask_yes() {
	local answer
	if [[ ! -t 0 ]]; then
		info "no terminal to ask: $1 (skipped)"
		return 1
	fi
	printf '%s Type yes to continue: ' "$1" >&2
	read -r answer
	[[ "$answer" == yes ]]
}

has() { command -v "$1" >/dev/null 2>&1; }

start_sudo() {
	[[ "$(id -u)" == 0 || "$DRY_RUN" == 1 ]] && return 0
	if ! has "$SUDO"; then
		warn "sudo is missing; steps that need root will fail"
		return 0
	fi
	say "Some steps need root. Enter your password$([[ "$OS" == darwin ]] && echo " (Homebrew may ask for it again)"):"
	"$SUDO" -v || return 1
	local parent=$$
	(while kill -0 "$parent" 2>/dev/null; do "$SUDO" -n true; sleep 50; done) >/dev/null 2>&1 &
	SUDO_KEEPALIVE_PID=$!
}

stop_sudo() {
	[[ -n "${SUDO_KEEPALIVE_PID:-}" ]] && { kill -KILL "$SUDO_KEEPALIVE_PID"; wait "$SUDO_KEEPALIVE_PID"; } 2>/dev/null
	return 0
}

# part <function> [args]: runs one part of a step with errexit, when the step itself is not called from if, || or &&.
# A failure sets the caller's local "failed" and the step goes on.
part() {
	local status errexit=0
	[[ $- == *e* ]] && errexit=1
	set +e
	( set -e; "$@" )
	status=$?
	[[ $errexit == 1 ]] && set -e
	# shellcheck disable=SC2034 # sets the calling step's local "failed"
	[[ $status == 0 ]] || { warn "$1 failed"; failed=1; }
	return 0
}

make_run_dir() { RUN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/dotfiles-setup.XXXXXX")"; }

# run_step <name>: runs step_<name> in a subshell with errexit, keeps its output, and records the result.
run_step() {
	local name="$1" function="step_${1//-/_}" status
	say ""
	say "== $name"
	( set -e; "$function" ) 2>&1 | tee "$RUN_DIR/step-$name.log"
	status=${PIPESTATUS[0]}
	if [[ $status == 0 ]]; then
		STEP_RESULTS+=("ok     $name")
	else
		STEP_RESULTS+=("FAILED $name")
		printf '%s\n' "$name" >> "$RUN_DIR/failed"
	fi
}

print_list() {
	[[ -s "$RUN_DIR/$1" ]] || return 0
	say ""
	say "$2"
	sort -u "$RUN_DIR/$1" | sed 's/^/  - /'
}

print_summary() {
	local result name
	say ""
	say "==================== summary ===================="
	say "system: $(system_description)"
	say "setup.sh at $(git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || echo unknown)$([[ "$DRY_RUN" == 1 ]] && echo ', dry run')"
	for result in "${STEP_RESULTS[@]}"; do say "  $result"; done
	if [[ -s "$RUN_DIR/failed" ]]; then
		while IFS= read -r name; do
			say ""
			if grep -q '^  ! ' "$RUN_DIR/step-$name.log"; then
				say "--- problems in $name"
				grep '^  ! ' "$RUN_DIR/step-$name.log" | sed 's/^/  | /'
			fi
			say "--- last lines of $name"
			tail -n 15 "$RUN_DIR/step-$name.log" | sed 's/^/  | /'
		done < "$RUN_DIR/failed"
	fi
	print_list manual "Do by hand:"
	print_list relogin "Log out and back in for:"
	print_list reboot "Restart the computer for:"
	say ""
	say "Full log: $LOG_FILE"
	say "================================================="
}

system_description() {
	if [[ "$OS" == darwin ]]; then
		echo "macOS $(sw_vers -productVersion 2>/dev/null) $(uname -m)"
	else
		echo "$(os_release_field PRETTY_NAME) $(uname -m), package manager $PACKAGE_MANAGER"
	fi
}

# put_file <path> [mode]: writes stdin to path when the content differs, after backing up the old file.
put_file() {
	local target="$1" mode="${2:-644}" staged="$RUN_DIR/staged.$$"
	cat > "$staged"
	if cmp -s "$staged" "$target"; then info "ok: $target"; return 0; fi
	if [[ -e "$target" ]]; then run cp -p "$target" "$target.backup-$RUN_STAMP"; fi
	run mkdir -p "$(dirname "$target")"
	run install -m "$mode" "$staged" "$target"
}

# put_root_file <path> [mode]: the same as root, without the backup.
put_root_file() {
	local target="$1" mode="${2:-644}" staged="$RUN_DIR/staged.$$"
	cat > "$staged"
	if cmp -s "$staged" "$target"; then info "ok: $target"; return 0; fi
	as_root mkdir -p "$(dirname "$target")"
	as_root install -m "$mode" "$staged" "$target"
}

# download <url> <file>
download() {
	run curl -fsSL --retry 3 -o "$2" "$1"
}
