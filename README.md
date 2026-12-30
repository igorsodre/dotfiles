# dotfiles

Sets up a new Linux or macOS machine for development (TypeScript, C#, Rust, Python, Go) with one command.

## New machine

```bash
git clone <this repo> ~/Documents/Projects/dotfiles
cd ~/Documents/Projects/dotfiles
./setup.sh
```

Run it as your own user, without `sudo`. It asks for your password once; on a Mac, Homebrew may ask again, because it
resets `sudo` before a step that needs root. Running it again is safe: steps that are
already done print `ok`. Every run first refreshes the package lists and upgrades the system (on Arch after
updating the keyrings, so an install from an older ISO can check today's signatures), pulls the zsh plugins and
powerlevel10k, and runs `vscode/install.sh`. mise installs only versions that are missing, so it keeps
the installed `latest` versions (`mise upgrade` moves them); a newer mise can move `lts` to a new Node major.

Supported systems: Arch and EndeavourOS, Debian and Ubuntu (26.04 LTS), Fedora, openSUSE Tumbleweed, and macOS.

At the end it prints a summary:

- the result of each step;
- the last lines of each failed step;
- what to do by hand, and whether to log out or reboot;
- the path of the full log in `~/.local/state/dotfiles/`.

When a step fails, paste the summary into a new Claude Code session.

## Options

```bash
./setup.sh --list               # the steps for this system
./setup.sh --only shell,git     # run only these steps
./setup.sh --skip kde-look      # run all steps except these
./setup.sh --dry-run            # print what would change; the run log is still written
./setup.sh --tuxedo             # install the TUXEDO drivers here too; TUXEDO laptops get them without it
./setup.sh --no-tuxedo          # skip the TUXEDO drivers on a TUXEDO laptop
./setup.sh --work               # also install the work apps (Slack; on a Mac also Figma, Zoom, draw.io and openconnect)
./setup.sh --keyboard 'us(altgr-intl)'  # use this keyboard layout instead of asking
./setup.sh --snap               # also install snapd (not on openSUSE), removing an apt pin that blocks it (TUXEDO OS, Linux Mint)
./setup.sh cleanup              # remove old themes, fonts and samba from this PC, after asking
./setup.sh vm-share <vm>        # share ~/Shared with a libvirt VM (docs/windows-vm.md)
```

## Steps

| step | what it does |
|---|---|
| system | sudo timeout, package manager settings, keyrings on Arch, a full system upgrade, extra repositories (VS Code, Brave, Mozilla), AUR helper on Arch |
| packages | the packages in `setup/packages.txt` for this distro; a command-line tool the distro lacks comes from mise or uv, and a desktop app from Flathub; removes the apps in its remove group (KCalc, Kate, Gwenview, VLC, xterm, the Plasma X11 session, EndeavourOS extras) when nothing else needs them; sets the Plasma Wayland session as the one SDDM opens |
| homebrew, brewfile | macOS: Homebrew and `setup/Brewfile` |
| devtools | mise (Node, pnpm, .NET 10, Go, Java from `config/mise/config.toml`), rustup, uv, and their tools |
| asdf-migrate | checks that mise, uv and rustup provide what asdf had, reinstalls its cargo crates, then removes asdf after asking (versions are not copied) |
| shell | oh-my-zsh, its plugins, powerlevel10k, links to `.zshrc`, `.p10k.zsh`, lsd settings, zsh as the login shell |
| git | git defaults and delta |
| editor | VS Code and Neovim (`vscode/install.sh`, see `vscode/README.md`) |
| services | Docker, libvirt, Bluetooth, ssh-agent (Linux) |
| kde-look, kde-panel | the Plasma look (`docs/kde-setup.md`) |
| mac-apps, mac-defaults | CopyQ, Flameshot, qBittorrent, LinearMouse, Rectangle, DockDoor, Hidden Bar, Ghostty, Colima, Caps Lock, login apps, the Dock, shortcuts and other macOS settings (`docs/mac-setup.md`) |

## Shell

`.zshrc` works on Linux and macOS. Functions are in `zsh/functions.zsh`: `doupgrade` (on apt it waits for apt's lock, stops PackageKit when that holds it, and upgrades through apt-fast, which setup installs from its Launchpad PPA on apt systems), `docker-clean`, `docker-nuke`,
`git-hide`, `git-unhide`, `git-hidden`, `clean-build-dirs`, `gateway-ip`, `kvm-nested`, `supercode <file>` to edit a
root-owned file in VS Code, and `find <text>` to search file names. `update-mirrors` picks fast nearby package
mirrors: on Arch and Manjaro it ranks the pacman mirror list with rate-mirrors, and on EndeavourOS
`update-mirrors-eos` also ranks its own list. On Ubuntu and distros based on it, such as TUXEDO OS (its Ubuntu-based
releases) and Linux Mint, it moves the Ubuntu archive entries to the fastest mirror that is no more than 2 days behind
archive.ubuntu.com. When all those entries use https, it picks an https mirror if one is fast and up to date. The country comes from
the time zone (`--country XX` overrides it), the security entry and other repositories stay as they are, and
`update-mirrors --restore` puts back the files from before the first run. Without rate-mirrors it uses a built-in speed
test. On TUXEDO OS this moves the archive entries off TUXEDO's copy of the Ubuntu archive, which on 2026-12-23 was 9.6
days behind Ubuntu's updates while its security copy was less than a day behind. TUXEDO's tuxedo-base-files package also ships the apt setting
`APT::Get::Always-Include-Phased-Updates "true"`, so updates Ubuntu still phases in arrive at once.
TUXEDO Tomte 2.x runs its tuxedo-mirrors module at every boot, which can put `tuxedo-ubuntu-mirrors.sources` back; with
Tomte 2.x, run `sudo tuxedo-tomte block tuxedo-mirrors` first. Tomte 3.x has no mirror module. On Fedora and its relatives it turns on dnf's `fastestmirror`. On Debian and openSUSE it prints why nothing needs
to change: their download servers already send each download to a nearby mirror. `LS`, `LL`, `LA`, `LST` and `LAT` list files
with lsd. Other notes are in `docs/notes.md`.

## Tests

```bash
setup/test/containers.sh            # runs setup.sh in Arch, Ubuntu, Fedora and openSUSE containers (needs Docker)
setup/test/kde-check.sh <cache>     # the KDE steps in a temporary home, with stub Plasma tools
setup/test/zsh-check.sh             # zsh/functions.zsh and .zshrc
setup/test/vm-check.sh              # vm-share against libvirt's test driver
setup/test/apt-mirror-check.sh      # update-mirrors on TUXEDO OS style apt sources in an Ubuntu container (needs Docker)
setup/test/apt-upgrade-check.sh     # doupgrade on apt while other processes hold apt's lock, in an Ubuntu container (needs Docker)
setup/test/mac-files-check.sh       # Brewfile, plists, LinearMouse and Ghostty configs, shellcheck
setup/test/mac-defaults-check.sh    # the macOS settings, GitHub app installs, login apps and Docker steps, with stub Mac commands
vscode/test.sh                      # the editor setup
```

Over SSH or a text console the `desktop` package group is skipped; `FORCE_DESKTOP=1 ./setup.sh` installs it anyway.
