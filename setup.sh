#!/usr/bin/env bash
# Sets up a new machine from this repo: packages, developer tools, shell, editor and desktop look. Safe to run again.
#
#   ./setup.sh                    run every step for this system
#   ./setup.sh --list             show the steps
#   ./setup.sh --only a,b         run only these steps
#   ./setup.sh --skip a,b         run all steps except these
#   ./setup.sh --dry-run          print what would change; the run log is still written
#   ./setup.sh --tuxedo           install the TUXEDO laptop drivers here too; TUXEDO laptops get them without it
#   ./setup.sh --no-tuxedo        skip the TUXEDO drivers on a TUXEDO laptop
#   ./setup.sh --work             also install the work apps (Slack; more on a Mac, see setup/Brewfile)
#   ./setup.sh --keyboard 'us(altgr-intl)'  use this keyboard layout instead of asking (br, 'us(altgr-intl)', ...)
#   ./setup.sh --snap             also install snapd (Linux, not openSUSE)
#   ./setup.sh cleanup            remove leftovers of earlier setups, after asking
#   ./setup.sh vm-share <vm>      share ~/Shared with a libvirt VM through virtiofs
#
# Run it as your own user. It asks for your password once; on a Mac, Homebrew may ask again.
# Every run writes a log to ~/.local/state/dotfiles/ and ends with a summary to paste when something failed.
# Bash reads a script while it runs it, so the braces make it read the whole file first: a git pull or edit during a run
# would otherwise run part of the new file.
# shellcheck source-path=SCRIPTDIR
{
set -o pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OS_RELEASE_FILE="${OS_RELEASE_FILE:-/etc/os-release}"
case "$(uname -s)" in
	Darwin) OS=darwin ;;
	Linux) OS=linux ;;
	*) echo "Unsupported system: $(uname -s)" >&2; exit 1 ;;
esac

source "$REPO_DIR/setup/lib/os.sh"
source "$REPO_DIR/setup/lib/core.sh"
source "$REPO_DIR/setup/lib/pkg.sh"
source "$REPO_DIR/setup/lib/fonts.sh"
source "$REPO_DIR/setup/steps/common.sh"
source "$REPO_DIR/setup/steps/linux.sh"
source "$REPO_DIR/setup/steps/mac.sh"
source "$REPO_DIR/setup/steps/kde.sh"
source "$REPO_DIR/setup/steps/vm.sh"
source "$REPO_DIR/setup/steps/cleanup.sh"

LINUX_STEPS="system packages devtools asdf-migrate shell git editor services kde-look kde-panel"
DARWIN_STEPS="homebrew brewfile devtools asdf-migrate shell git editor mac-apps mac-defaults"
WITH_TUXEDO=auto
WITH_WORK=0
WITH_SNAP=0
KEYBOARD=""
FORCE_DESKTOP="${FORCE_DESKTOP:-0}"
ONLY=""
SKIP=""
COMMAND=steps
COMMAND_ARGS=()

usage() { awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; }

step_list_value() {
	if [[ -z "$2" || "$2" == -* ]]; then echo "$1 needs a list of steps, for example $1 shell,git (see ./setup.sh --list)" >&2; return 1; fi
	echo "$2"
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--list) COMMAND=list ;;
		--only) ONLY="$(step_list_value "$1" "${2:-}")" || exit 1; shift ;;
		--only=*) ONLY="$(step_list_value --only "${1#*=}")" || exit 1 ;;
		--skip) SKIP="$(step_list_value "$1" "${2:-}")" || exit 1; shift ;;
		--skip=*) SKIP="$(step_list_value --skip "${1#*=}")" || exit 1 ;;
		--dry-run) DRY_RUN=1 ;;
		--tuxedo) WITH_TUXEDO=1 ;;
		--no-tuxedo) WITH_TUXEDO=0 ;;
		--work) WITH_WORK=1 ;;
		--snap) WITH_SNAP=1 ;;
		--keyboard) KEYBOARD="${2:-}"; shift ;;
		--keyboard=*) KEYBOARD="${1#*=}" ;;
		-h | --help) usage; exit 0 ;;
		cleanup | vm-share) COMMAND="$1" ;;
		-*) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
		*)
			[[ "$COMMAND" == vm-share ]] || { echo "Unknown argument: $1" >&2; usage >&2; exit 1; }
			COMMAND_ARGS+=("$1")
			;;
	esac
	shift
done

if [[ "$(id -u)" == 0 ]]; then
	echo "Run setup.sh as your own user, without sudo. It asks for your password when it needs root." >&2
	exit 1
fi

if [[ "$OS" == darwin ]]; then ALL_STEPS="$DARWIN_STEPS"; else ALL_STEPS="$LINUX_STEPS"; fi
if [[ "$COMMAND" == list ]]; then
	printf '%s\n' $ALL_STEPS
	exit 0
fi

PACKAGE_MANAGER="$(detect_package_manager)"
# asdf's shims would hide the rustup, cargo and dotnet that the devtools step installs.
PATH="$(printf '%s' "$PATH" | tr ':' '\n' | grep -vxF -e "${ASDF_DATA_DIR:-$HOME/.asdf}/shims" -e "$HOME/.asdf/shims" | paste -sd: -)"
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:$MISE_SHIMS:$HOME/.dotnet/tools:$HOME/go/bin:$PATH"
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
export USER="${USER:-$(id -un)}"

# Steps run in subshells, so a Homebrew installed by one step is put on PATH here, before each step.
load_brew_env() {
	if [[ -x /opt/homebrew/bin/brew ]]; then
		eval "$(/opt/homebrew/bin/brew shellenv)"
	elif [[ -x /usr/local/bin/brew ]]; then
		eval "$(/usr/local/bin/brew shellenv)"
	fi
}

selected_steps() {
	local step
	for step in $ALL_STEPS; do
		[[ -z "$ONLY" || ",$ONLY," == *",$step,"* ]] || continue
		[[ ",$SKIP," == *",$step,"* ]] && continue
		echo "$step"
	done
}

for name in ${ONLY//,/ } ${SKIP//,/ }; do
	[[ " $ALL_STEPS " == *" $name "* ]] || { echo "Unknown step: $name (see ./setup.sh --list)" >&2; exit 1; }
done

# xkb's lists of layouts and variants, when this system has them; evdev.extras.xml holds the less common ones.
known_keyboard() {
	local rules=/usr/share/X11/xkb/rules/evdev.lst extras=/usr/share/X11/xkb/rules/evdev.extras.xml layout="${1%%(*}" variant=""
	[[ "$1" == *"("* ]] && { variant="${1#*(}"; variant="${variant%)}"; }
	[[ -f "$rules" ]] || return 0
	if sed -n '/^! layout/,/^$/p' "$rules" | awk -v want="$layout" '$1 == want { found = 1 } END { exit !found }'; then
		[[ -z "$variant" ]] && return 0
		sed -n '/^! variant/,/^$/p' "$rules" | awk -v want="$variant" -v layout="$layout:" '$1 == want && $2 == layout { found = 1 } END { exit !found }' && return 0
	fi
	[[ -f "$extras" ]] && grep -qF "<name>$layout</name>" "$extras" && { [[ -z "$variant" ]] || grep -qF "<name>$variant</name>" "$extras"; }
}
if [[ -n "$KEYBOARD" ]] && { [[ ! "$KEYBOARD" =~ ^[a-z]+(\([A-Za-z0-9_-]+\))?$ ]] || ! known_keyboard "$KEYBOARD"; }; then
	echo "--keyboard needs an xkb layout such as br or 'us(altgr-intl)'" >&2
	exit 1
fi
if [[ "$COMMAND" == steps && "$OS" == linux && -z "$KEYBOARD" && " $(selected_steps | tr '\n' ' ') " == *" kde-look "* ]] && is_plasma; then
	KEYBOARD="$(choose_keyboard)"
fi

make_run_dir
trap 'stop_sudo; rm -rf "$RUN_DIR"' EXIT
mkdir -p "$STATE_DIR"
exec > >(tee -a "$LOG_FILE") 2>&1
say "setup.sh $(date '+%Y-%m-%d %H:%M') on $(system_description)"
start_sudo || { echo "Could not get root; stopping." >&2; exit 1; }

case "$COMMAND" in
	cleanup) run_step cleanup ;;
	vm-share) VM_NAME="${COMMAND_ARGS[0]:-}"; run_step vm-share ;;
	*) for step in $(selected_steps); do load_brew_env; run_step "$step"; done ;;
esac
print_summary
[[ -s "$RUN_DIR/failed" ]] && exit 2
exit 0
}
