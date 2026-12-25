# KDE Plasma setup

`./setup.sh` sets most of the look with commands (the `kde-look` and `kde-panel` steps):

- global theme Orchis-dark, colours OrchisDark, Plasma style Orchis-dark;
- application style Kvantum with the Orchis-dark Kvantum theme;
- window decoration Orchis-dark_Nvidia, icons Magna-Dark-Icons, cursor Adwaita, splash Sweet-Mars;
- task switcher "Thumbnail Grid", no hot corner for Overview;
- keyboard layout: in a terminal, setup asks whether the key to the right of L says Ç, and picks Portuguese (Brazil) for yes or English (US, intl., AltGr dead keys) for no; Enter answers yes when the system layout (from `localectl`) is Brazilian and no otherwise; without a terminal it uses the system layout, or Brazilian when none is set; `--keyboard` overrides both;
- Caps Lock as Escape, key repeat delay 200 ms and rate 40/s;
- default apps: VS Code for text, Markdown, JSON and YAML; Firefox for web links, HTML and FLAC; nomacs for images; Haruna for video and other audio; Okular for PDF;
- the Plasma Wayland session, which SDDM opens at the next login when the last session was X11 or none (the packages step);
- start with an empty session, desktop and lock screen wallpapers;
- the screen locks after 300 minutes idle, and the password is needed from 30 s after the lock;
- on mains power: dim after 10 minutes, screen off after 30 minutes, sleep after 7 hours;
- on battery: dim after 9 minutes, screen off after 10 minutes, sleep after 30 minutes;
- global shortcuts: CopyQ on Meta+V, Spectacle region capture on Print, KRunner on Alt+F2, and the others in `setup/steps/kde.sh`;
- Konsole: the Sodre profile with the MonaLisa colours and its background picture; no menu bar, toolbar or window title bar;
- the bottom panel, built once by `setup/kde/panel.js` after you log in to Plasma.

The settings below have no stable command, so set them in System Settings.

## Panel (if it was not built)

The panel step needs a running Plasma session. After your first login, run:

```bash
./setup.sh --only kde-panel
```

The first run removes every panel, on every screen, and builds one bottom panel with the tray icons set as on the original machine. Later runs leave that panel alone. To build it again, remove the panel, add an empty one, and run the step again.

## Tiling layout (25% / 50% / 25%)

1. Press Meta+T to open the tile editor.
2. Choose the three-column layout, then drag the borders so the columns are about 25%, 50% and 25% wide.
3. Set the padding to 4 px.
4. Press Escape. Hold Shift while you drag a window to drop it into a tile.

Do this once on each screen.

## Mouse acceleration (flat)

1. System Settings > Mouse & Touchpad > Mouse.
2. Pick the mouse in the device list.
3. Set "Pointer acceleration" to "None".

On Wayland the setting is stored per device, so set it again for a new mouse.

## Login screen (SDDM)

1. System Settings > Colors & Themes > Login Screen (SDDM).
2. Pick the theme, then "Change Background" to choose a picture from `~/Pictures/Wallpapers`.
3. Click "Apply" and enter your password.

## Check the result

- Open a new Konsole window: it uses the Sodre profile, the MonaLisa colours and the background picture.
- Press Meta+V: CopyQ opens. Press Print: Spectacle asks for a region.
- Press Alt+Tab: the switcher shows a grid of thumbnails.
