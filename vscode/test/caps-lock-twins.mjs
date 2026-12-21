// Usage: node vscode/test/caps-lock-twins.mjs <default-escape-keybindings.json>
// The host suite writes that file. On Linux VS Code reads Caps Lock by its position, so the xkb remap to Escape does not reach Escape shortcuts.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const KEYBINDINGS = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'keybindings.json');
const START = '\t// Caps Lock twins of the default Escape shortcuts, written by test/caps-lock-twins.mjs.';
const END = '\t// End of Caps Lock twins.';

function twinLines(escapeBindings) {
	const seen = new Set();
	const lines = [];
	for (const binding of escapeBindings) {
		const twin = { key: '[CapsLock]', command: binding.command };
		if (binding.when) twin.when = binding.when;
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
	const escapeBindings = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
	const text = fs.readFileSync(KEYBINDINGS, 'utf8');
	const start = text.indexOf(START);
	const end = text.indexOf(END);
	if (start < 0 || end < start) throw new Error(`markers not found in ${KEYBINDINGS}`);
	const block = [START, twinLines(escapeBindings).join(',\n'), END].join('\n');
	fs.writeFileSync(KEYBINDINGS, text.slice(0, start) + block + text.slice(end + END.length));
	console.log(`wrote ${twinLines(escapeBindings).length} Caps Lock shortcuts to ${KEYBINDINGS}`);
}

main();
