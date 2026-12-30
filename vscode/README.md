# VS Code setup that replaces Rider / WebStorm

This folder makes VS Code behave like the JetBrains IDEs with the "Sodré" keymap and IdeaVim,
for TypeScript work. It is written for Linux and macOS. So far it is tested on Linux only; the
macOS checks are in the QA list.

- `settings.json`, `keybindings.json`: linked into VS Code's default profile.
- `extensions.txt`: Marketplace extensions to install. Settings Sync is off, so add a new extension here
  to get it on every machine. `install.sh` never uninstalls one (see "Old extensions").
- `extension/jb-services/`: a local extension that adds a JetBrains-like **Services** panel.
- `install.sh`: installs missing tools, links the files, installs the extensions, checks Neovim. When bob's Neovim works, it
  also writes that Neovim's full path into the repo `settings.json`
  (`vscode-neovim.neovimExecutablePaths.linux` or `.darwin`), because a VS Code started from the
  Dock or a menu does not see bob's `PATH`. Commit that change.
- `test.sh`: automated tests (see "Tests").
- `../nvim/`: one Neovim config for VS Code (through vscode-neovim) and for the terminal.

## Install

1. Install VS Code and a package manager.

   - Arch: `yay -S visual-studio-code-bin`. The package manager, pacman, is built in.
   - Debian, Ubuntu, Fedora, openSUSE: Microsoft's `.deb` or `.rpm` from
     https://code.visualstudio.com/download. apt, dnf or zypper is built in.
   - Alpine: run `apk add bash sudo` as root first (`doas` works too). bob's Neovim needs glibc, which
     Alpine does not have, so `install.sh` installs Alpine's own `neovim` package, which may not be
     the pinned version. VS Code on Alpine is untested.
   - macOS: Homebrew from https://brew.sh, then `brew install --cask visual-studio-code`.

   Use the Microsoft build of VS Code. The open-source builds cannot use some Microsoft
   extensions (for example the C# debugger).

   Put bob's folder first in `PATH` (`.zshrc` already does this). On Linux
   it is `$HOME/.local/share/bob/nvim-bin`. On macOS it is
   `"$HOME/Library/Application Support/bob/nvim-bin"`, because bob keeps its files there.

2. Close VS Code and run `./install.sh` as your own user. Do not run it with `sudo`: it stops,
   because as root it would set up root's home. It runs `sudo` itself where it needs root, and
   sudo asks for your password.
   - It installs the missing tools: git, python3, a C compiler, node, npm, curl, unzip, xz (on
     Linux, to unpack the FiraCode Nerd Font), fd, ripgrep, tree-sitter-cli, bob and a browser. It finds the package manager from
     `/etc/os-release`: pacman (Arch), apt (Debian, Ubuntu, Mint), dnf (Fedora, RHEL), zypper
     (openSUSE) or apk (Alpine). When the manager rejects the whole list, it tries the packages one
     by one. On Rocky and AlmaLinux, fd, ripgrep, tree-sitter-cli and chromium come from EPEL:
     run `sudo dnf install epel-release` first. On RHEL, follow the EPEL project's own steps. On macOS it uses `brew install` and
     `brew install --cask google-chrome`; if Apple's Command Line Tools are missing, it opens
     their installer and you run the script again afterwards.
   - Some tools have no usable package, so it puts them in `~/.local/bin` without sudo:
     - bob: only Arch and Homebrew package it. Elsewhere the script downloads bob's release
       from GitHub and checks its sha256.
     - tree-sitter: Neovim's treesitter plugin needs 0.26.1 or later. Many
       distro releases ship an older one, so the script downloads the release from GitHub.
     - These two downloads need glibc 2.39 (bob on x64: 2.38). Ubuntu 24.04, Debian 13, Rocky 10 and
       openSUSE Leap 16 have it. On older releases the script builds the tools with `cargo`
       if it is there, and otherwise prints the command. They need Rust 1.87 or later, so use rustup
       if the distro's Rust is older.
     - fd: Debian and Ubuntu name the command `fdfind`, so the script links `~/.local/bin/fd` to it.
   - When FiraCode Nerd Font is missing, it downloads it from the Nerd Fonts GitHub release, checks
     its sha256, and installs it in your user font folder: `~/.local/share/fonts` on Linux,
     `~/Library/Fonts` on macOS. `settings.json` uses it in the editor and the terminal.
   - It runs `bob use` with the version in `../nvim/.nvim-version` when bob's Neovim is another
     version.
   - It links `/usr/local/bin/rg` to ripgrep with sudo, for Todo Tree (see below). It only links
     to an `rg` owned by root (or Homebrew's on macOS).
   - It moves your current `settings.json` and `keybindings.json` to `Code/User/backup-<date>/`
     and links the repo files in their place.
   - It moves old Neovim plugin data (the old lsp-zero setup) to `~/.local/share/nvim.backup-<date>`.
     Nothing is deleted.
   - It checks the tools again, and the Caps Lock setting on KDE.
   - It ends with a "Needs attention" list when something is missing. Most items include the
     command that fixes them.
   - `--skip-extensions` skips the extension installs. `--no-install` installs no tools and only
     reports what is missing.

3. Do the manual steps that `install.sh` prints:
   - **Turn off Settings Sync**: Command Palette > "Settings Sync: Turn Off". The repo owns
     the settings now. A change you make in the VS Code UI is written to the repo file, because it
     is a link. Commit it like any other change.
   - `setup.sh` already does the next two, except Caps Lock on desktops other than KDE. Do them by hand if you ran only
     `install.sh`.
   - **Caps Lock as Escape** (system wide):
     - KDE: System Settings > Keyboard > Key Bindings > "Caps Lock behavior" > "Make Caps Lock an
       additional Esc". Or `kwriteconfig6 --file kxkbrc --group Layout --key Options caps:escape`,
       then log out and back in.
     - macOS: System Settings > Keyboard > Keyboard Shortcuts > Modifier Keys. Pick each keyboard
       in the list at the top (the built-in one and the ABNT2 one) and set Caps Lock to Escape.
       macOS saves this per keyboard.
     - Keep the system setting even though VS Code has its own Caps Lock shortcuts (below). It
       stops the key from switching on capitals and makes it Escape in other apps.
   - **macOS key repeat**: `defaults write com.microsoft.VSCode ApplePressAndHoldEnabled -bool false`,
     then restart VS Code. Without it, holding `j` shows the accent menu instead of moving.

To copy the setup to another machine: clone the dotfiles repo and run the same steps.

### Old extensions

These were installed before and are left out on purpose: they are retired, only for Windows, built into
VS Code now, covered by another extension, or not used. Remove them from a machine that has them:

```bash
for id in shan.code-settings-sync ms-vscode-remote.remote-wsl mark-wiemer.vscode-autohotkey-plus-plus \
	grapecity.gc-excelviewer dotjoshjohnson.xml dunstontc.viml mikestead.dotenv irongeek.vscode-env \
	formulahendry.auto-close-tag formulahendry.auto-rename-tag naumovs.color-highlight \
	christian-kohler.path-intellisense steoates.autoimport zignd.html-css-class-completion \
	kreativ-software.csharpextensions firefox-devtools.vscode-firefox-debug angular.ng-template \
	johnpapa.angular2 ms-azuretools.vscode-docker ms-vscode.powershell ms-vsliveshare.vsliveshare; do
	code --uninstall-extension "$id"
done
```

Auto Rename Tag must go: `editor.linkedEditing` does the same job, and both could edit a tag at once.
`xadillax.viml` replaces `dunstontc.viml`, which was last updated in 2018.
The Angular Language Service must go too: with it, the first "add cursor below" in a file did nothing in
the tests.

### Caps Lock in VS Code

On Linux, VS Code reads Caps Lock by its position on the keyboard, so the KDE remap to Escape does
not reach VS Code's Escape shortcuts. `keybindings.json` holds a `[CapsLock]` copy of each default
Escape shortcut, between the "Caps Lock twins" comments. The copies apply on Linux only
(`!isMac`): the macOS remap is expected to send a real Escape (untested). `test/caps-lock-twins.mjs` writes them
from VS Code's own list. Do not edit them by hand.

When a VS Code update adds Escape shortcuts, the host suite check "every default Escape shortcut
has a Caps Lock twin" fails and prints the command that rewrites the list.

The other way, the setting `"keyboard.dispatch": "keyCode"`, was not used. With the Brazilian
layout it moves shortcuts on punctuation keys, such as `Ctrl+;`, to other keys.

### ripgrep for Todo Tree

Todo Tree looks for ripgrep in places where VS Code no longer keeps it. `settings.json` points it
at `/usr/local/bin/rg` on both systems, and `install.sh` links that path to ripgrep. On an Intel
Mac, Homebrew already installs ripgrep there.

## Keymap ("Sodré" on top of the VSCode keymap)

Rider's "Sodré" keymap is `~/.config/JetBrains/Rider<version>/keymaps/Sodré.xml`. It is built on
JetBrains' "VSCode" keymap, so VS Code already has the base. Only its overrides are ported.

| Action | Linux | macOS | Note |
|---|---|---|---|
| Back | Shift+F12 | Shift+F12 | Replaces "Go to References" |
| Duplicate line | Ctrl+Shift+D | Cmd+Shift+D | Replaces "Show Run and Debug" |
| Join lines | Ctrl+J | Cmd+J | Replaces "Toggle Panel" |
| Hide all tool windows | Ctrl+; then Ctrl+H | Cmd+; then Cmd+H | Closes the panel and both side bars |
| Resume (debugger) | F6 | F6 | Only while paused. VS Code's F6 = Pause is removed, as in the Sodré keymap |
| Add cursor above/below | Ctrl+Shift+Up/Down | Cmd+Shift+Up/Down | On macOS this replaces "select to the start/end of the file"; Option+Cmd+Up/Down also adds a cursor |
| Next/previous tab | Ctrl+PageDown/PageUp | Cmd+Option+Right/Left, or Cmd+Shift+]/[ | VS Code default, same keys as JetBrains' "VSCode OSX" keymap |
| Find / replace in the file | Ctrl+F / Ctrl+H | Cmd+F / Cmd+Option+F | VS Code default, in normal, insert and visual mode. On macOS, Cmd+H hides the app |
| Find / replace in all files | Ctrl+Shift+F / Ctrl+Shift+H | Cmd+Shift+F / Cmd+Shift+H | VS Code default |
| Format | Shift+Alt+F | Shift+Option+F | |
| ESLint fix | Shift+Alt+D | Shift+Option+D | |

Not ported, VS Code keeps its default: Ctrl+Shift+G (inline chat in Rider, Source Control in
VS Code) and Ctrl+Shift+[ (collapse to definitions in Rider, fold in VS Code).

## Vim (vscode-neovim)

VS Code runs a real Neovim with the config in `../nvim`. The same config runs in the terminal.

- From `.ideavimrc`: leader is `,`, the dead-key mark jumps (`à` = `` `a ``, `á` = `'a`, and so
  on, for the ABNT2 keyboard), `n`/`N` centred, surround, ReplaceWithRegister (`gr`),
  argument text object (`aa`/`ia`), system clipboard with `cp`/`cP`/`cv`/`cV`, and `gc` to
  comment (built into Neovim, so vim-commentary is not needed).
- Insert mode like IdeaVim: Ctrl+W goes to the end of the word (`<Esc>ea`), Ctrl+B to its start
  (`<Esc>bi`). In normal mode Ctrl+W closes the editor tab, as in Rider.
- Which Ctrl keys go to Vim and which to VS Code is set in `vscode-neovim.ctrlKeysForNormalMode`
  and `ctrlKeysForInsertMode` in `settings.json`. The lists start from your `sethandler` lines,
  with these differences: insert-mode Ctrl+E stays with VS Code (Emmet expand), Ctrl+\
  stays with VS Code because vscode-neovim cannot take it, and normal mode also sends Ctrl+/,
  Ctrl+Backspace and Ctrl+Delete to Vim.
- From `.vimrc`: `:W`/`:Q` typos, `,p` paste without losing the register, `,y`/`,Y` copy to the
  system clipboard, `,s` replace the word under the cursor, `,a`/`,d` previous/next editor,
  `,h`/`,v` split, yank highlight, persistent undo.
- **Select function or method**: `vaf`/`vif` (whole function / its body), `vac`/`vic` (class). They
  also work with operators: `daf`, `yif`, `cif`. They use the language server's document symbols, so
  `af`/`ac` work in any language with a symbol provider (tried with pyright and Roslyn). `if`/`ic`
  need a body in `{ }` that spans several lines, with the `{` at the end of its line; Python, Lua,
  Ruby and Vim script have none. Without one, the message says the function or class has no
  multi-line { } body. In a Vim file, one line that the language server cannot read, such as
  `sethandler` in `.ideavimrc` or a Vim9 `def`, hides every function in that file. An arrow function
  that returns an expression, such as `() => foo(...)` or `() => <div/>`, has no body for `if`, even
  when the expression spans several lines. In JavaScript and TypeScript a variable, a constant, or a
  class or object property counts as a function when its value is an arrow function or a function
  expression (also `async`, and also when wrapped in a call such as `memo(...)` or
  `useCallback(...)`); a `=>` in its type does not count. With no match, the operator is cancelled
  and a message says why, including an LSP timeout or error. Known limit: `if` can select too few
  lines when JSX text has an apostrophe right after an opening tag. In C#, a `=>` method that
  returns a multi-line `{ }` initializer selects the initializer. A lone `}` inside a multi-line
  string of C#, C++, Java or Rust also ends the body too early.
- **Backticks**: ``vi` ``, ``va` ``, ``di` ``, ``ci` `` and so on also work on template literals
  that span lines or have another literal inside `${ }`, in JavaScript, TypeScript and Go.
  JavaScript and TypeScript use the syntax parsers that `install.sh` builds; without them, and in
  Go, a simpler scan of the file finds the literals. Elsewhere they are Vim's own and work within
  one line. On a keyboard where the backtick is a dead key, such as ABNT2, press the backtick and
  then Space. Pressing the backtick twice can leave Vim waiting for a mark name.
- **Previous and next function**: Ctrl+1 and Ctrl+2 (Cmd+1 and Cmd+2 on the Mac), in normal, visual
  and insert mode. They work in the same languages as `vaf`. They stop at functions, methods,
  getters, and constants or properties that hold a function, also inside a call such as `memo(...)`
  or `useCallback(...)`. They skip `const ids = items.map(...)`, hooks that return a value such as
  `useMemo(...)`, and callbacks without a title. A function inside another method call, such as
  `Object.assign(() => ...)`, is skipped too, except for `debounce`, `throttle`, `memoize`, `once`
  and tRPC's `query`, `mutation` and `subscription`. They stop at `describe` and `it` blocks, but
  TypeScript does not report every `.each` block. Inside an editor they replace the Numbered
  Bookmarks keys that jump to bookmarks 1 and 2, and VS Code's keys for editor groups 1 and 2.
  "Numbered Bookmarks: List" in the Command Palette still reaches those bookmarks. Press `''` (two
  single quotes) to go back after a jump. In VS Code, Ctrl+O uses the history of VS Code, which does
  not record short jumps. In a terminal Neovim they need a terminal that sends Ctrl+1 as its own
  key.
- Other text objects come from nvim-various-textobjs with its default keys, for example
  `ii`/`ai` (indentation), `im`/`am` (one member of a call chain), `iq`/`aq` (any quote).
  `iv`/`av` is the camelCase or snake_case segment, as in the old config. The plugin's one-key
  maps (`r`, `R`, `C`, `n`, `L`, `Q`, `|`, `!`, `.`, `gw`, `gW`, `gG`, `g;`) are turned off, so
  those keys keep their Vim meaning in visual and operator-pending mode.
- Terminal-only plugins (file tree, Telescope, completion, LSP, treesitter, theme) do not load
  inside VS Code.

Neovim is pinned in two places so an update does not break it again:
`../nvim/.nvim-version` (the Neovim version, through bob) and `../nvim/lazy-lock.json` (the
plugin commits). To update on purpose: run `:Lazy update` in Neovim, run `./test.sh`, and commit
the new lock file if the tests pass.

## Debugging several apps at once (Services panel)

The **Services** panel sits in the bottom panel, next to Terminal. The status bar shows how many
services are running; click it for a quick list.

- It reads the package list of `pnpm-workspace.yaml` (or npm/yarn `workspaces`) and lists the
  `package.json` scripts of each package it matches. Patterns can use `*`, `**` (up to 4 folder
  levels), `?`, `[abc]`, `{a,b}` and `!` exclusions; an entry that expands to more than 1000 patterns
  is cut off with an error. It also lists your `launch.json` configurations and compounds, but not
  configurations in a `.code-workspace` file or in user settings. Two packages with the same name are shown as `name (folder)`. If a folder's
  packages or `launch.json` cannot be read, the panel shows the error at the top. A progress bar shows
  after Refresh, and while the services first load if the panel is open.
- A stopped script or configuration has Debug and Run buttons; a stopped group has Debug. A
  running item has Stop and Restart, and a partly running group has all three.
  An item that is still starting has Stop. Restart keeps the mode it was started in.
- A script runs as `pnpm run <script>` in a JavaScript Debug Terminal, so the debugger attaches
  to the Node processes the script starts. `--debug` is not needed. It attaches to a process
  whose script is in the workspace folder, or in the folder of ts-node, ts-node-dev, tsx,
  vite-node, Next.js, babel-node or a test runner (mocha, jest, ava, tape, tap).
  It does not attach to a process whose script is in another package under `node_modules`, or
  outside the workspace folder (a global install, an `npx` download). The tests cover a plain
  `node` script. The tool list was checked against js-debug's own matcher with stand-in files,
  not with the real tools; attaching to each restart of `nest start --watch` is expected but not
  tested yet (Mac QA list).
- **Groups**: "New Group" saves a set of services you start and stop together (like a JetBrains
  compound run configuration). It is saved in the repo's `.vscode/launch.json` as a compound,
  and that path is added to `.git/info/exclude`, so git does not show it. The group goes to VS
  Code's workspace storage instead when `launch.json` is tracked by git, a `.gitignore` rule
  keeps it visible to git, the file has comments or entries you wrote, it or `.vscode` is a symbolic
  link, it cannot be parsed or written, or git cannot be run. The Services log says which. Deleting a group removes only
  what the panel wrote; your own compounds are left alone.
- Packages that depend on `@temporalio/worker` get `TEMPORAL_DEBUG=1`. The Temporal TypeScript
  SDK docs say this turns on the Worker's `debugMode`, which removes the Worker's limit on workflow
  execution time, so a paused breakpoint is not treated as a stuck workflow. Not tested here yet.
- A Vite dev script (`vite`, `vite dev`, also inside `pnpm build:lib && vite` or `concurrently
  "vite" ...`) also opens Chrome with the debugger attached when Vite prints its `Local:` URL. VS
  Code reads that line from every terminal. With one Vite app in the window, any port counts. With
  several, or next to Next.js or Storybook, the port tells them apart: `--port` in the script, or a
  plain number in `server.port` of `vite.config.*`. If that port
  is taken, Vite moves to the next one and Chrome does not open, or opens the page of the app that
  holds the port. When the panel cannot read an app's port, that app can open the page of
  another app, Next.js or Storybook. This part is not tested yet: the Linux machine had no Chrome.
  It is on the Mac QA list.
- Each VS Code window has its own Services panel for its own monorepo. There is no view across
  windows.

## What does not migrate

These JetBrains features have no free equivalent in VS Code that I found, or only a partial one:

- Debugger: "Jump to line" / "Set next statement" and field watchpoints (data breakpoints).
  VS Code's JavaScript debugger does not report support for either. Also "Force return",
  "Disable until another breakpoint is hit" and "Remove once hit".
- Refactoring: Safe Delete, Change Signature, Type Hierarchy. "Find All References" and
  "Call Hierarchy" exist.
- Changelists (VS Code has one change list plus staging) and shelving (use `git stash`).
- `ideajoin` (smart join lines in Vim). `J` joins plainly.
- Moving panels to match JetBrains: VS Code stores view positions in its internal database, not in
  `settings.json`, so the repo cannot carry them. Drag views by hand once if you want.
- Cross-window Services view (see above).

## C# (only the C# and NuGet Gallery extensions are installed)

- **C# extension** (`ms-dotnettools.csharp`): free, MIT source, Roslyn language server. Its
  debugger (vsdbg) is licensed only for Microsoft builds of VS Code.
- **C# Dev Kit**: adds a solution explorer and test explorer. Under the Visual Studio Community
  licence terms it is free for individuals, academic use, open-source work, and organisations
  with up to 5 users; other companies need a Visual Studio subscription.
- **DotRush**: MIT, open-source debugger (netcoredbg), works in open-source VS Code builds.
- In Neovim: `roslyn.nvim` (language server) and `easy-dotnet.nvim` (build, test, debug).
- JetBrains has a free non-commercial licence for Rider and WebStorm (individuals, sends
  telemetry, not for paid work), and a perpetual fallback licence after 12 months of paid use.
- ReSharper for VS Code was announced with a free non-commercial tier (not checked).

## Tests

`./test.sh` runs in throwaway folders: your real VS Code and Neovim data are not used. The
Neovim stage reads `../nvim/lazy-lock.json` and may rewrite it with the same content. Extensions
and plugins are cached in `~/.cache/dotfiles-vscode-test`. It is written for Linux and macOS and
has run on Linux so far.

- Static checks: the JSON files parse, five overrides (duplicate line, join lines, hide all,
  add cursor above and below) have a Linux and a macOS binding, the Ctrl-key lists.
- Unit tests of the Services extension (`node --test test/unit/`).
- Neovim: plugins restored from the lock file, startup prints nothing, mappings, and the
  function/class text objects on a TypeScript fixture.
- VS Code host suite (`test/host`): runs inside VS Code. Settings and extensions, Vim through
  vscode-neovim, and a Services group that starts two apps of a fixture monorepo, stops both at a
  breakpoint, and stops them. Also Restart in run mode, Stop all, and deleting the group. It checks
  that every default Escape shortcut has a Caps Lock twin, and that the ripgrep path in the repo
  `settings.json` exists.
- Keystroke suite (`test/keys`): starts VS Code with a DevTools port and sends real key events
  for Find and Replace (file and all files, in normal, insert and visual mode), Duplicate line, Join lines, Add cursor below, Back, tab switching, Hide all (side bar and
  panel), Resume, the Ctrl+W cases, and Caps Lock leaving insert mode. It does not press Format, ESLint fix or Add cursor above.
  The ABNT2 dead key is emulated, so try it by hand once.
- `install.sh` in a temporary home, with fake `code`, `sudo`, `bob`, `pacman` and `brew` commands
  that only log their calls. It checks the `bob use` call, the ripgrep link (and that a user-owned
  `rg` is never linked), that `--no-install` calls none of them, and that the script refuses to run
  as root. On Linux it then runs the script with a fake `/etc/os-release` for Ubuntu, Debian,
  Mint, Fedora, openSUSE, Alpine, Arch and Rocky, with most tools missing, and checks the exact
  package list, a package manager that rejects one name, and the downloads of bob and tree-sitter
  with a fake `curl`: a failed download, a wrong checksum, a program that does not run, and a
  good one.

`./test.sh --quick` skips the keystroke suite and the `install.sh` test.
