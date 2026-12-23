# macOS setup

Run `./setup.sh` from the repo folder. It installs Homebrew and the `setup/Brewfile`, the developer tools,
the shell, CopyQ, and the settings below. Some steps need you to click in System Settings, because macOS asks
the person at the Mac for those permissions.

## What setup.sh does

- Homebrew, then everything in `setup/Brewfile` (command-line tools, Ghostty, Rectangle, Raycast, DockDoor,
  LinearMouse, Chrome, Firefox, the FiraCode fonts, Colima and the Docker command). Slack comes only with
  `./setup.sh --work`. For https on local dev servers, open Firefox once, then run `mkcert -install`; it asks for
  your password.
- CopyQ 17 from its GitHub release, checked against a fixed SHA-256, signed locally, with Option+V to open it.
- LinearMouse with a setting that reverses scrolling for mice only. The trackpad keeps natural scrolling.
- UnnaturalScrollWheels is removed, because LinearMouse replaces it.
- Ghostty with the colours and background of the Konsole profile.
- Colima for Docker, started at login.
- A login agent that maps Caps Lock to Escape with `hidutil` without `--matching`, which is meant to cover every keyboard (not tested on a Mac).
- Finder, Dock, keyboard and screenshot settings with `defaults write`.

## Steps in System Settings

### Accessibility permissions

System Settings > Privacy & Security > Accessibility. Turn on:

- CopyQ (to paste the chosen item; needed again after every CopyQ update: remove it with the minus button and add it again),
- LinearMouse,
- Rectangle,
- Raycast,
- DockDoor.

If UnnaturalScrollWheels is still in the list, remove it.

### Documents folder access

The repo lives in ~/Documents, and the LinearMouse and Ghostty settings are files in the repo.
When macOS asks whether LinearMouse or Ghostty may access the Documents folder, click Allow.
If you clicked Don't Allow, turn it on in System Settings > Privacy & Security > Files and Folders.

### Open at login

Open each app once and turn on its "Launch at login" setting: LinearMouse, Rectangle, Raycast, DockDoor, Stats.
CopyQ starts at login through `~/Library/LaunchAgents/com.dotfiles.copyq.plist`.

### Natural scrolling

Keep System Settings > Trackpad > Scroll & Zoom > "Natural scrolling" on.
LinearMouse reverses only the mouse wheel.

### Caps Lock as Escape

The login agent is meant to map Caps Lock on every keyboard. If a keyboard still sends Caps Lock, for example one plugged in after login, set it per keyboard:

1. System Settings > Keyboard > Keyboard Shortcuts > Modifier Keys.
2. Choose the keyboard at the top.
3. Set "Caps Lock key" to "Escape".

### Keyboard layout

System Settings > Keyboard > Text Input > Edit. Add "Brazilian - ABNT2" for the Brazilian keyboard.

### Raycast

Raycast asks for its own shortcut on first start. Pick one that does not use Option+V (CopyQ uses it).

## Docker

Colima runs the Docker engine in a small VM. The first start downloads its image:

```bash
colima start
docker run --rm hello-world
```

## Check the result

- Press Option+V: CopyQ opens.
- Scroll with a mouse wheel and with the trackpad: they move in opposite directions, as on Linux and Windows.
- Open Ghostty: it uses FiraCode Nerd Font, the MonaLisa colours and the background picture.
