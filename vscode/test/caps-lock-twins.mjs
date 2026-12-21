// Usage: node vscode/test/caps-lock-twins.mjs <default-escape-keybindings.json>
// The host suite writes that file. On Linux VS Code reads Caps Lock by its position, so the xkb remap to Escape does not reach Escape shortcuts.
// The macOS remap is expected to send a real Escape (untested), so the twins are Linux only.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const KEYBINDINGS = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'keybindings.json');
const START = '\t// Caps Lock twins of the default Escape shortcuts, written by test/caps-lock-twins.mjs.';
const END = '\t// End of Caps Lock twins.';

export function twinWhen(when) {
	return when ? `!isMac && (${when})` : '!isMac';
}

function twinLines(escapeBindings) {
	const seen = new Set();
	const lines = [];
	for (const binding of escapeBindings) {
		const twin = { key: '[CapsLock]', command: binding.command, when: twinWhen(binding.when) };
		if (binding.args !== undefined) twin.args = binding.args;
		const line = `\t${JSON.stringify(twin)}`;
		if (!seen.has(line)) {
			seen.add(line);
			lines.push(line);
		}
	}
	return lines;
}

function main() {
	if (process.platform !== 'linux') throw new Error('run this on Linux: the default shortcuts differ per system');
	const escapeBindings = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
	if (!Array.isArray(escapeBindings) || escapeBindings.length === 0) {
		throw new Error(`${process.argv[2]} holds no Escape shortcuts; keybindings.json was not changed`);
	}
	const text = fs.readFileSync(KEYBINDINGS, 'utf8');
	const start = text.indexOf(START);
	const end = text.indexOf(END);
	if (start < 0 || end < start) throw new Error(`markers not found in ${KEYBINDINGS}`);
	const block = [START, twinLines(escapeBindings).join(',\n'), END].join('\n');
	fs.writeFileSync(KEYBINDINGS, text.slice(0, start) + block + text.slice(end + END.length));
	console.log(`wrote ${twinLines(escapeBindings).length} Caps Lock shortcuts to ${KEYBINDINGS}`);
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
