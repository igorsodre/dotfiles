import fs from 'node:fs';
import path from 'node:path';

const vscodeDir = process.argv[2];
let failed = 0;

function check(name, ok, detail) {
	console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}${!ok && detail ? `: ${detail}` : ''}`);
	if (!ok) failed += 1;
}

function stripLineComments(text) {
	return text.replace(/^\s*\/\/.*$/gm, '');
}

const settings = JSON.parse(fs.readFileSync(path.join(vscodeDir, 'settings.json'), 'utf8'));
check('settings.json is plain JSON', typeof settings === 'object');
const keybindings = JSON.parse(stripLineComments(fs.readFileSync(path.join(vscodeDir, 'keybindings.json'), 'utf8')));
check('keybindings.json parses', Array.isArray(keybindings));

const PAIRED_COMMANDS = ['editor.action.copyLinesDownAction', 'editor.action.joinLines', 'runCommands', 'editor.action.insertCursorAbove', 'editor.action.insertCursorBelow'];
for (const command of PAIRED_COMMANDS) {
	const linux = keybindings.filter((binding) => binding.command === command && /!isMac/.test(binding.when || ''));
	const mac = keybindings.filter((binding) => binding.command === command && /(^|[^!])isMac/.test(binding.when || ''));
	const macKeysUseCmd = mac.every((binding) => binding.key.includes('cmd+'));
	check(`${command} has a Linux binding and a Cmd binding for macOS`, linux.length === 1 && mac.length === 1 && macKeysUseCmd, `linux=${linux.length} mac=${mac.length}`);
}

const CLASHES_LEFT_TO_VSCODE = ['ctrl+shift+g', 'ctrl+shift+['];
const clashing = keybindings.filter((binding) => CLASHES_LEFT_TO_VSCODE.includes(binding.key));
check('VS Code keeps its own Ctrl+Shift+G and Ctrl+Shift+[', clashing.length === 0, clashing.map((binding) => binding.key).join(', '));

const normalKeys = settings['vscode-neovim.ctrlKeysForNormalMode'];
const insertKeys = settings['vscode-neovim.ctrlKeysForInsertMode'];
check('normal-mode Ctrl+W goes to VS Code (IdeaVim: n-x:ide)', !normalKeys.includes('w'));
check('insert-mode Ctrl+W, B, K, L and N go to Neovim (IdeaVim: a:vim or i:vim)', ['w', 'b', 'k', 'l', 'n'].every((key) => insertKeys.includes(key)));
check('Ctrl key lists hold only keys vscode-neovim accepts', [...normalKeys, ...insertKeys].every((key) => /^([a-z]|\/|\]|backspace|delete)$/.test(key)), [...normalKeys, ...insertKeys].join(' '));
check('normal-mode Ctrl+D goes to Neovim (IdeaVim: n:vim)', normalKeys.includes('d') && !insertKeys.includes('d'));

const extensions = fs.readFileSync(path.join(vscodeDir, 'extensions.txt'), 'utf8').split('\n').filter((line) => line && !line.startsWith('#'));
check('extensions.txt lists vscode-neovim', extensions.includes('asvetliakov.vscode-neovim'));
check('extensions.txt has no duplicates', new Set(extensions).size === extensions.length);

process.exit(failed ? 1 : 0);
