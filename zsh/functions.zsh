# Shell functions, loaded by .zshrc on Linux and macOS.

# An alias with the name of a function makes `name() {` a parse error that stops this file, and hides a `function name {`.
unalias _confirm invert_horizontal_video find docker-clean docker-nuke docker-ps docker-stop gateway-ip git-hide git-unhide git-hidden \
	clean-build-dirs install-ranked-mirrors update-mirrors update-mirrors-eos update-all-mirrors \
	apt-wait-for-locks doupgrade kvm-nested init-localstack supercode 2>/dev/null

_confirm() {
	local reply
	read -r "reply?$1 [y/N] "
	[[ $reply == [yY]* ]]
}

# With one argument that is not a path or an option, searches file names under . (case-insensitive).
find() {
	if (( $# == 1 )) && [[ $1 != -* && $1 != */* && ! -e $1 ]]; then
		command find . -iname "*$1*"
	else
		command find "$@"
	fi
}

# Shows Docker's disk use, then asks before each prune.
docker-clean() {
	(( $+commands[docker] )) || { print -u2 "docker is not installed"; return 1 }
	docker system df
	_confirm "Remove unused images, stopped containers, networks and build cache?" || return 1
	docker system prune -a -f
	_confirm "Also remove ALL unused volumes, named ones too (their data is lost)?" && docker volume prune -a -f
	return 0
}

# Removes every container and every volume, after you type "nuke".
docker-nuke() {
	(( $+commands[docker] )) || { print -u2 "docker is not installed"; return 1 }
	local -a ids=(${(f)"$(docker ps -aq)"}) vols=(${(f)"$(docker volume ls -q)"})
	print "containers: ${#ids}  volumes: ${#vols}"
	(( ${#ids} + ${#vols} )) || { print "nothing to remove"; return 0 }
	local answer
	read "answer?Type nuke to remove all of them: "
	[[ $answer == nuke ]] || return 1
	(( ${#ids} )) && docker rm -f -- "${ids[@]}"
	(( ${#vols} )) && docker volume rm -- "${vols[@]}"
	return 0
}

docker-ps() { docker ps --format 'table {{.ID}}\t{{.Names}}\t{{.Status}}\t{{.Ports}}' "$@" }

docker-stop() {
	local -a ids=(${(f)"$(docker ps -q)"})
	(( ${#ids} )) || { print "no running containers"; return 0 }
	docker stop -- "${ids[@]}"
}

gateway-ip() {
	if [[ $OSTYPE == darwin* ]]; then
		route -n get default | awk '/gateway:/{print $2; exit}'
	else
		ip route show default | awk '{print $3; exit}'
	fi
}

# Keeps local edits to tracked files out of git status and commits (for example a local config).
git-hide() { (( $# )) || { print -u2 "usage: git-hide <file>..."; return 1 }; git update-index --skip-worktree -- "$@" }
git-unhide() { (( $# )) || { print -u2 "usage: git-unhide <file>..."; return 1 }; git update-index --no-skip-worktree -- "$@" }
git-hidden() { git ls-files -v | awk '/^S /{print substr($0, 3)}' }

# Lists the node_modules and dist folders under the current folder, then asks before deleting them.
clean-build-dirs() {
	local -a dirs=(${(f)"$(command find . -mindepth 1 -type d \( -name '.*' -prune -o \( -name node_modules -o -name dist \) -prune -print \) 2>/dev/null)"})
	dirs=(${dirs#./})
	(( ${#dirs} )) || { print "nothing to delete"; return 0 }
	print -l -- $dirs
	_confirm "Delete these ${#dirs} folders?" || return 1
	rm -rf -- "${dirs[@]}"
}

# install-ranked-mirrors <mirrorlist> <rate-mirrors arguments...>: installs the ranked list only when it has servers, after a dated backup.
function install-ranked-mirrors {
	local target=$1 ranked
	shift
	(( $+commands[rate-mirrors] )) || { print -u2 "rate-mirrors is not installed"; return 1 }
	ranked=$(mktemp) || return 1
	if ! rate-mirrors "$@" >| $ranked || ! grep -q '^Server' $ranked; then
		print -u2 "rate-mirrors found no servers, so $target was not changed"
		rm -f $ranked
		return 1
	fi
	sudo cp $target $target.$(date +%Y%m%d-%H%M%S).bak && sudo install -m 644 $ranked $target
	local status_=$?
	rm -f $ranked
	return $status_
}

# update-mirrors: points this distro's package sources at fast nearby mirrors; Ubuntu-based systems also take --restore, --country XX and --dry-run.
function update-mirrors {
	local distro=$(. /etc/os-release 2>/dev/null && print -r -- " $ID $ID_LIKE ")
	if [[ $distro != *" ubuntu "* ]] && (( $# )); then
		print -u2 "update-mirrors: options are only for Ubuntu-based systems"
		return 2
	fi
	case $distro in
		*" manjaro "*) install-ranked-mirrors /etc/pacman.d/mirrorlist manjaro ;;
		*" arch "*) install-ranked-mirrors /etc/pacman.d/mirrorlist arch --max-delay 43200 ;;
		*" ubuntu "*) python3 "$DOTFILES/zsh/apt-mirror.py" "$@" ;;
		*" fedora "*)
			if grep -qix 'fastestmirror *= *\(true\|1\|yes\)' /etc/dnf/dnf.conf; then
				print "ok: dnf already uses the fastest mirror"
			elif dnf --version 2>/dev/null | grep -q dnf5; then
				sudo dnf config-manager setopt fastestmirror=True
			else
				sudo dnf install -y dnf-plugins-core && sudo dnf config-manager --save --setopt=fastestmirror=True
			fi ;;
		*" debian "*) print "Debian's deb.debian.org is a CDN (a worldwide server network), so it already serves from nearby" ;;
		*suse*) print "openSUSE's download server already sends each download to a nearby mirror" ;;
		*) print -u2 "update-mirrors: no mirror ranking for this system"; return 1 ;;
	esac
}

function update-mirrors-eos { install-ranked-mirrors /etc/pacman.d/endeavouros-mirrorlist endeavouros }
function update-all-mirrors { update-mirrors && update-mirrors-eos && paru -Syyu }

# Updates the system packages and the tools this repo installs.
# apt-get fails at once while another process holds its lists lock, and deleting the lock file lets two apt runs
# write the package lists together. PackageKit (used by Discover) starts again by D-Bus when it is needed.
apt-wait-for-locks() {
	(( $+commands[fuser] )) || return 0
	local -a locks=(/var/lib/apt/lists/lock /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/cache/apt/archives/lock)
	local -a pids
	local name i
	for (( i = 0; i < 12; i++ )); do
		pids=(${=${"$(sudo fuser $locks 2>/dev/null)"//[^0-9 ]/}})
		(( ${#pids} )) || return 0
		name="$(ps -o comm= -p $pids[1])"
		if [[ $name == packagekitd ]]; then
			print "PackageKit holds apt's lock, so it is stopped"
			sudo systemctl stop packagekit
			continue
		fi
		(( i )) || print "Waiting for $name (pid $pids[1]) to let go of apt's lock"
		sleep 5
	done
	print -u2 "$name (pid $pids[1]) still holds apt's lock after a minute. If it is stuck, run: sudo kill $pids[1]. Deleting the lock file does not stop it."
	return 1
}

doupgrade() {
	if [[ $OSTYPE == darwin* ]]; then
		brew update && brew upgrade && brew cleanup
	elif (( $+commands[paru] || $+commands[yay] )); then
		local aur=yay
		(( $+commands[yay] )) || aur=paru
		$aur -Syu || return
		local -a orphans=(${(f)"$(pacman -Qtdq)"})
		(( ${#orphans} )) && sudo pacman -Rns -- "${orphans[@]}"
	elif (( $+commands[pacman] )); then
		sudo pacman -Syu
	elif (( $+commands[apt-get] )); then
		local apt=apt-get
		(( $+commands[apt-fast] )) && apt=apt-fast
		apt-wait-for-locks && sudo apt-get update && sudo $apt upgrade --with-new-pkgs -y && sudo apt-get autoremove -y
	elif (( $+commands[dnf] )); then
		sudo dnf upgrade --refresh
	elif (( $+commands[zypper] )); then
		sudo zypper dup
	fi
	(( $+commands[flatpak] )) && flatpak update -y
	(( $+commands[mise] )) && mise upgrade
	(( $+commands[rustup] )) && rustup update
	(( $+commands[cargo-install-update] )) && cargo install-update -a
	(( $+commands[uv] )) && uv tool upgrade --all
	local dir
	for dir in ${ZSH_CUSTOM:-$HOME/.oh-my-zsh/custom}/{plugins,themes}/*(N/); do
		[[ -d $dir/.git ]] && git -C $dir pull --ff-only --quiet
	done
	(( $+functions[omz] )) && omz update
	return 0
}

# Reads whether nested virtualization is on (1 or Y) for AMD or Intel KVM.
kvm-nested() { cat /sys/module/kvm_{amd,intel}/parameters/nested 2>/dev/null }

invert_horizontal_video() {
	local input="$1" filename extension output cmd
	for cmd in ffmpeg ffprobe; do
		(( $+commands[$cmd] )) || { print -u2 "$cmd is not installed"; return 1 }
	done
	[[ $# -eq 1 && -f $input && -r $input ]] || { print -u2 "usage: invert_horizontal_video <video file>"; return 1 }
	if ! ffprobe -v error -select_streams v:0 -show_entries stream=codec_type -of csv=p=0 -- "$input" 2>/dev/null | grep -qx video; then
		print -u2 "not a supported video file: $input"
		return 1
	fi
	filename="${input:t}"
	extension="${filename:e}"
	if [[ -n $extension && $filename != .* ]]; then
		output="${input:r}_corrected.$extension"
	else
		output="${input}_corrected.mp4"
	fi
	[[ -e $output ]] && { print -u2 "output already exists: $output"; return 1 }
	print "Input:  $input\nOutput: $output"
	ffmpeg -hide_banner -nostdin -n -i "$input" -map 0:v:0 -map '0:a?' -vf hflip \
		-c:v libx264 -preset veryfast -crf 18 -pix_fmt yuv420p -c:a copy "$output"
}

init-localstack() {
	(
		cd "$DOTFILES" || return
		sudo mkdir -p .data/localstack/init .data/localstack/lambdas/code
		sudo rm -f .data/localstack/init/*
		sudo cp init-localstack.sh .data/localstack/init/
		sudo chmod +x .data/localstack/init/init-localstack.sh
		sudo chown -R 1001:1001 .data
		docker compose up -d localcloud
	)
}

# Edits root-owned files in VS Code: VS Code edits a copy as you, and sudo writes it back (new files are owned by root).
# The full path is passed because sudo looks the editor up in secure_path, not in your PATH.
function supercode {
	(( $# )) || { print -u2 "usage: supercode <file>..."; return 1 }
	(( $+commands[code] )) || { print -u2 "VS Code's code command is not on PATH"; return 1 }
	SUDO_EDITOR="$commands[code] --wait" sudo -e -- "$@"
}
