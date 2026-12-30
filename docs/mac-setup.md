# macOS setup

Run `./setup.sh` from the repo folder, or `./setup.sh --work` on a work Mac. Then do the steps under "By hand" below:
permissions and a few app settings that setup.sh cannot set.

On a new Mac, `git` first asks to install Apple's Command Line Tools. Accept, wait for the installer, then clone the repo.
Stay near the Mac during the first run, which took about 30 minutes in a test. In the middle macOS asks whether to open
Visual Studio Code. Click Open, or the run waits there. Homebrew may ask for your password more than once, because it resets `sudo` before a step that needs
root.

## What setup.sh installs

- Homebrew and everything in `setup/Brewfile`. With `--work` also Slack, Figma, Zoom, draw.io and openconnect.
- CopyQ, Flameshot and qBittorrent from their GitHub releases, because Homebrew disabled their casks. Each download is
  checked against a fixed SHA-256 and signed locally. To update one, change its version and checksums at the top of
  `setup/steps/mac.sh`. The checksum is the `digest` of the file in the project's GitHub release.
- Colima for Docker, started at login. When Docker Desktop is installed, setup.sh does not start Colima or change
  Docker's settings, but Homebrew still installs Colima and its own `docker` commands.
- UnnaturalScrollWheels is removed, because LinearMouse replaces it.

For https on local dev servers, open Firefox once, then run `mkcert -install`. It asks for your password.

If Homebrew stops because an app already exists in /Applications, move that app to the Trash and run
`./setup.sh` again with the same options.

## Keyboard shortcuts

| Action | Keys | Comes from |
|---|---|---|
| Window to the left or right half | Ctrl+Option+Left / Right | Rectangle |
| Window to the other monitor | Ctrl+Option+Cmd+Left / Right | Rectangle |
| Maximize the window | Ctrl+Option+M | Rectangle |
| Minimize the window | Cmd+M | macOS |
| Switch windows, also minimized ones | Cmd+Tab | DockDoor |
| Switch between the windows of the current app | Option+` | DockDoor |
| Clipboard history | Option+V | CopyQ |
| Screenshot | Cmd+F9 (not tested yet; the setting says `Ctrl+F9`, and Qt apps call Cmd "Ctrl" on a Mac) | Flameshot |
| New terminal window | Ctrl+Option+T, set by hand | Shortcuts, Ghostty |
| Raycast | Cmd+F1, set by hand | Raycast |
| Spotlight | Ctrl+F11 | macOS |

Most other macOS shortcuts are turned off, including Cmd+Shift+3, 4 and 5 for screenshots. The list is
`setup/mac/defaults/com.apple.symbolichotkeys.plist`. Turn one on again in System Settings > Keyboard > Keyboard Shortcuts,
but also change that file, or the next run turns it off.

## Settings that setup.sh writes

The Dock, shortcuts, keyboard layouts, Rectangle, DockDoor and Hidden Bar settings are in `setup/mac/defaults/`. Caps Lock
is in `setup/mac/com.dotfiles.capslock-escape.plist`. The other macOS settings are in `step_mac_defaults` in
`setup/steps/mac.sh`. Shortcuts and keyboard layouts that are not in the
files are kept.

| Area | Settings |
|---|---|
| Dock | no pinned items, no recent apps, smallest icons, no magnification, no launch animation, left side, hidden with a 1000-second delay; Spaces keep their order |
| Caps Lock | Escape on every keyboard, applied again every minute for keyboards connected later |
| Keyboard | fast key repeat, no accent menu while a key is held, F1 to F12 work as function keys |
| Keyboard layouts | adds Brazilian ABNT2, U.S. International PC and ABC, and shows the input menu in the menu bar |
| Desktop | dark mode all day, no icons, disks or widgets on the desktop, a click on the wallpaper does nothing |
| Window tiling of macOS | off for dragging to an edge, to the top and with Option; no margins around tiled windows |
| Finder | list view, folders first, hidden files, all extensions, no warning when an extension changes, path bar and status bar, new windows open the home folder, search looks in the current folder, no warning when emptying the Trash, Trash items deleted after 30 days, no `.DS_Store` files on network and USB disks |
| Screenshots of macOS | PNG files in `~/Pictures/Screenshots` |
| Flameshot | its first settings; it asks where to save, starting in `~/Pictures` |
| Rectangle | the shortcuts above, no shortcuts for corners and thirds, snap areas, a repeated shortcut does nothing, a double click on a title bar maximizes the window (the macOS action for it is set to None), starts at login, skips its welcome window and its first notice about macOS tiling |
| DockDoor | the window switcher shortcuts above, shown without delay; a line next to the active app in the Dock, seen only if you bring the Dock back |
| Hidden Bar | hides the menu bar icons again after 30 seconds, uses the full bar when expanded, does not open its settings window at start |
| CopyQ | Option+V, saves what you copy, 1000 items, pastes the chosen item and closes |
| LinearMouse | the mouse wheel scrolls the other way than the trackpad |
| Ghostty | the colours and background of the Konsole profile |

The trackpad is not changed.

### The Dock

macOS has no setting that removes the Dock, so setup.sh hides it. Minimized windows come back with Cmd+Tab. To get the
Dock back:

```bash
defaults delete com.apple.dock autohide-delay && killall Dock
```

Then it shows when the pointer touches the left edge. Remove the `autohide-delay` lines from
`setup/mac/defaults/com.apple.dock.plist` too, or the next run hides it again.

### Get the old settings back

Before setup.sh changes the Dock, the shortcuts, the keyboard layouts, Rectangle, DockDoor or Hidden Bar, it saves the
old settings in `~/.local/state/dotfiles/` and prints the file name. Each run that changes something adds a file, so the
oldest one has the settings from before setup.sh. If the first run
printed only `ok: com.apple.dock`, it changed nothing there, so there is nothing to put back. If it printed
`defaults write` lines for an app but no "old settings of", the app had no settings yet: use only `defaults delete`,
because later files have the settings of setup.sh. To put them back, for example for the Dock:

```bash
defaults delete com.apple.dock
defaults import com.apple.dock ~/.local/state/dotfiles/com.apple.dock.backup-<time>.plist
killall -KILL Dock
```

The next `./setup.sh` run changes them again, unless you also change the file in `setup/mac/defaults/`. These commands have
not been tested on a Mac. The other macOS settings are not saved. Old LinearMouse and Ghostty files are kept next to the
new ones as `<file>.backup-<time>`.

## By hand

Do these in order after the first run.

The apps start during the run. macOS asks once for each new app from Homebrew whether to open it.
Click Open each time; until then the app does nothing, although it looks started. Rectangle
shows a window that asks for its permission. Leave it open until step 1 is done, because closing it quits Rectangle. If
you closed it, open Rectangle again.

### 1. Permission to control other apps, and Screen Recording

The names below are from macOS 27.3. The order of the clicks comes from Apple's and Rectangle's text and is not tested yet.
On earlier versions this list is called Accessibility or "Device Control and Data Access".

1. Open System Settings > Privacy & Security > System & App Protection Override.
2. Click + and choose the app under "Recently Requested". If it is not there, click "Choose App…" and pick it in
   /Applications.
3. Click "Override System Protections", confirm, and enter your password. This lets the app control the whole Mac. The other
   choice, "Choose Apps", limits it to the apps you pick, and then Rectangle moves only the windows of those apps.
4. Do steps 2 and 3 for CopyQ, LinearMouse, Rectangle, Raycast, DockDoor and Hidden Bar. If an app is not offered,
   look for it under Privacy & Security > Accessibility. Flameshot should need only step 5 (not tested yet).
   Do not add Ghostty: it does not need this, and the commands you run in it can probably use its permission (not tested).
5. Go back and open Screen Recording (its full name can be "Screen & System Audio Recording"). Turn on DockDoor and
   Flameshot. macOS may ask to quit and reopen the app.
6. If UnnaturalScrollWheels is in the list of step 1, remove it.

CopyQ and Flameshot need this again after each update: remove the app from the list and add it again.

### 2. Documents folder

The LinearMouse and Ghostty settings are files in this repo, which is in ~/Documents. When macOS asks whether one of them
may access the Documents folder, click Allow. If you clicked Don't Allow, turn it on in System Settings >
Privacy & Security > Files & Folders.

### 3. Raycast

1. Open Raycast and go through its first screens.
2. Open its settings with Cmd+, and find the Raycast hotkey under General.
3. Click it and press Cmd+F1.

### 4. Log out and back in

This loads the keyboard layouts, key repeat and dark mode. Then check:

- **Keyboard layouts**: System Settings > Keyboard > Text Input > Edit. If "Brazilian - ABNT2" or
  "U.S. International - PC" is missing, click +, choose the language, then the layout. Switch layouts with the input menu
  in the menu bar.
- **Login apps**: CopyQ, Raycast, DockDoor, LinearMouse, Stats, Hidden Bar and Flameshot start through
  `~/Library/LaunchAgents/com.dotfiles.login-apps.plist`, and Rectangle starts itself. Turn "Launch at login" off in the
  first group, in case an earlier setup turned it on. If one does not start, look for it in System Settings > General > Login Items & Extensions.
- **Caps Lock**: if a keyboard still sends Caps Lock after a minute, open System Settings > Keyboard >
  Keyboard Shortcuts > Modifier Keys, choose the keyboard at the top, and set "Caps Lock key" to "Escape".
- **Natural scrolling**: keep System Settings > Trackpad > Scroll & Zoom > "Natural scrolling" on.

### 5. Hidden Bar

Hold Cmd and drag the menu bar icons you want to hide to the left of Hidden Bar's separator.
Its own switch for starting at login stays off, because the login apps job starts it. Its hiding is
reported not to work on the macOS 27.4 beta. Thaw (`brew install --cask thaw`) is an alternative to try.

### 6. VS Code

Turn off Settings Sync: Command Palette > "Settings Sync: Turn Off". See `vscode/README.md`.

### 7. Shortcut for a new terminal window

Not tested on a Mac yet. It should also work while Ghostty is closed.

1. Open the Shortcuts app and create a shortcut named "New terminal".
2. Add the "New Terminal" action of Ghostty and leave Location set to Window. If the action is not in the list, open Ghostty
   once and look again.
3. Open the details of the shortcut, click "Add Keyboard Shortcut" and press Ctrl+Option+T.
4. Press Ctrl+Option+T. If Ghostty asks whether the shortcut may control it, allow it.

## Docker

Skip this section if you use Docker Desktop: `colima start` makes Colima the active Docker context. To switch back, run
`docker context use desktop-linux`.

Colima runs the Docker engine in a small VM. The first start downloads its image:

```bash
colima start
docker run --rm hello-world
```

## Check the result

- Press each shortcut in the table above.
- Press Caps Lock in a text field: no capitals.
- Scroll with a mouse wheel and with the trackpad: they move in opposite directions.
- Open Ghostty: it uses FiraCode Nerd Font, the MonaLisa colours and the background picture.
- Move the pointer to the left edge: the Dock does not show.
- Run `./setup.sh` again: the mac-apps and mac-defaults steps print no `defaults write` line, and mac-defaults prints `ok: all defaults already set`.
  A few commands, such as the CopyQ settings, run every time.
