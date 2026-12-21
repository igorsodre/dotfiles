# Sourced by install.sh and test.sh.
# bob finds its folder with the Rust dirs crate, which ignores XDG_DATA_HOME on macOS.
bob_dir() {
	if [[ "$(uname -s)" == Darwin ]]; then
		echo "$HOME/Library/Application Support/bob"
	else
		echo "${XDG_DATA_HOME:-$HOME/.local/share}/bob"
	fi
}
