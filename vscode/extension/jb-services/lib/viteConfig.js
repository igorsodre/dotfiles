const fs = require('fs');
const path = require('path');

const VITE_CONFIG_FILES = ['js', 'mjs', 'ts', 'cjs', 'mts', 'cts'].map((extension) => `vite.config.${extension}`);

// Matches the text before the `{` of `export default {`, `defineConfig({` or `defineConfig(({ mode }) => ({`.
const EXPORTED_OBJECT_START = /(?:\bexport\s+default|\bmodule\.exports\s*=)\s*(?:defineConfig\s*\(\s*)?(?:(?:async\s*)?\([^()]*\)\s*(?::\s*[\w.<>]+\s*)?=>\s*\(\s*)?$/;

function blankStringsAndComments(text) {
	return text.replace(/\/\/.*|\/\*[\s\S]*?\*\/|"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\[\s\S]|[^`\\])*`/g, (match) => (match[0] === '/' ? ' ' : '""'));
}

function enclosingBrace(code, index) {
	let depth = 0;
	for (let i = index - 1; i >= 0; i--) {
		if (code[i] === '}') depth++;
		else if (code[i] === '{' && depth-- === 0) return i;
	}
	return -1;
}

// Returns the port only when the text leaves no doubt about it; a wrong port would keep Chrome from ever opening.
function literalServerPort(text) {
	const code = blankStringsAndComments(text);
	if (/\bport\s*=(?!=)/.test(code)) return undefined;
	const ports = [...code.matchAll(/\bport\s*:/g)];
	if (ports.length !== 1) return undefined;
	const literal = code.slice(ports[0].index).match(/^port\s*:\s*(\d+)\s*[,}]/);
	const server = enclosingBrace(code, ports[0].index);
	if (!literal || server < 0 || !/\bserver\s*:\s*$/.test(code.slice(0, server))) return undefined;
	const config = enclosingBrace(code, server);
	if (config < 0 || !EXPORTED_OBJECT_START.test(code.slice(0, config))) return undefined;
	return code.slice(server).includes('...') ? undefined : Number(literal[1]);
}

function readViteConfigPort(dir) {
	const file = VITE_CONFIG_FILES.map((name) => path.join(dir, name)).find((candidate) => fs.existsSync(candidate));
	if (!file) return undefined;
	try {
		return literalServerPort(fs.readFileSync(file, 'utf8'));
	} catch {
		return undefined;
	}
}

module.exports = { VITE_CONFIG_FILES, literalServerPort, readViteConfigPort };
