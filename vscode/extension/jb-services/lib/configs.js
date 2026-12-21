const CONFIG_MARKER = 'jbServices';

// js-debug matches these globs against the script path of each new Node process (argv[1]).
// The entries after $KNOWN_TOOLS$ cover dev tools whose Node process runs a script from the tool's own folder.
const AUTO_ATTACH_PATTERNS = ['${workspaceFolder}/**', '!**/node_modules/**', '**/$KNOWN_TOOLS$/**', '**/node_modules/{ts-node-dev,vite-node,next,tsx}/**', '**/node_modules/.bin/vite-node'];
const FILE_COMMANDS = new Set(['cd', 'echo', 'rm', 'mkdir', 'cp', 'mv', 'ls', 'cat']);
const OTHER_VITE_COMMANDS = new Set(['build', 'preview', 'optimize']);

function scriptConfigName(pkg, script) {
	return `${pkg.name} › ${script}`;
}

// Splits a shell command into the word lists of its parts; a quoted argument, as in `concurrently "vite"`, is a part of its own.
function commandParts(command) {
	const parts = [[]];
	const quotedParts = [];
	for (const [token] of command.matchAll(/(?:"[^"]*"|'[^']*'|[^\s&;|()"'])+|[&;|()\n]+/g)) {
		const quoted = token.match(/^"([^"]*)"$|^'([^']*)'$/);
		if (/^[&;|()\n]/.test(token)) {
			parts.push([]);
		} else if (quoted) {
			const text = quoted[1] === undefined ? quoted[2] : quoted[1];
			quotedParts.push(...commandParts(text));
			if (!/\s/.test(text) && !isViteWord(text)) parts.at(-1).push(text);
		} else {
			parts.at(-1).push(token.replace(/["']/g, ''));
		}
	}
	return [...parts, ...quotedParts];
}

function isViteWord(word) {
	return /^(.*\.bin\/)?vite$/.test(word) || /(^|\/)vite\/bin\/vite\.js$/.test(word);
}

function startsOtherViteCommand(words) {
	return words.some((word, index) => OTHER_VITE_COMMANDS.has(word) && !['--mode', '-m'].includes(words[index - 1]));
}

function viteDevArguments(command) {
	for (const part of commandParts(command)) {
		const words = part.slice(part.findIndex((word) => !/^\w+=/.test(word)));
		const index = words.findIndex(isViteWord);
		if (index >= 0 && !FILE_COMMANDS.has(words[0]) && !startsOtherViteCommand(words)) return words.slice(index + 1);
	}
	return undefined;
}

function isViteDevScript(scriptEntry) {
	return scriptEntry.command.includes('vite') && viteDevArguments(scriptEntry.command) !== undefined;
}

// Next.js and Storybook print a "Local:" line like Vite's.
function printsLocalUrl(scriptEntry) {
	return /\b(next|storybook)\b/.test(scriptEntry.command) && commandParts(scriptEntry.command).some((words) => words.some((word) => /^(.*\.bin\/)?(next|storybook)$/.test(word)));
}

function namesAnotherRoot(args) {
	return args.some((word, index) => {
		const isOptionValue = index > 0 && /^-[^=]*$/.test(args[index - 1]);
		return !word.startsWith('-') && !isOptionValue && !['dev', 'serve'].includes(word);
	});
}

// Returns undefined when the port is not certain.
function certainVitePort(pkg, scriptEntry) {
	const args = viteDevArguments(scriptEntry.command) || [];
	const portAt = args.findIndex((word) => /^--port(=|$)/.test(word));
	if (portAt >= 0) {
		const value = args[portAt].includes('=') ? args[portAt].slice('--port='.length) : args[portAt + 1];
		return /^\d+$/.test(value || '') ? Number(value) : undefined;
	}
	const usesOtherConfig = args.some((word) => /^(--config|-c)(=|$)/.test(word)) || namesAnotherRoot(args);
	const changesFolder = commandParts(scriptEntry.command).some((words) => words[0] === 'cd');
	return usesOtherConfig || changesFolder ? undefined : pkg.viteConfigPort;
}

function shellQuote(word) {
	return /^[\w:.@/+-]+$/.test(word) ? word : `'${word.replace(/'/g, `'\\''`)}'`;
}

function runCommandScript(command) {
	const quoted = String(command || '').match(/^\S+ run ([\s\S]+)$/);
	if (!quoted) return undefined;
	return quoted[1].startsWith("'") ? quoted[1].slice(1, -1).replace(/'\\''/g, "'") : quoted[1];
}

// debug-server-ready can match a line from any terminal of the window. The exact port keeps the apps apart, but misses an app that Vite moved to a free port.
function viteUrlPattern(pkg, scriptEntry, otherPorts) {
	const exact = pkg.sharesLocalUrls ? certainVitePort(pkg, scriptEntry) : undefined;
	const others = otherPorts.length ? `(?!(?:${otherPorts.join('|')})(?![0-9]))` : '';
	const port = exact || `${others}[0-9]+`;
	return `Local:\\s+(https?://(?:localhost|127\\.0\\.0\\.1):${port}(?=[/\\s]|$)\\S*)`;
}

// otherPorts are the certain ports of the other Vite apps that run while this one starts.
function scriptDebugConfig(pkg, scriptEntry, packageManager, otherPorts = []) {
	const config = {
		type: 'node-terminal',
		request: 'launch',
		name: scriptConfigName(pkg, scriptEntry.script),
		command: `${packageManager} run ${shellQuote(scriptEntry.script)}`,
		cwd: pkg.dir,
		autoAttachSmartPattern: [...AUTO_ATTACH_PATTERNS],
		skipFiles: ['<node_internals>/**'],
		[CONFIG_MARKER]: true
	};
	if (pkg.isTemporalWorker) {
		config.env = { TEMPORAL_DEBUG: '1' };
	}
	if (isViteDevScript(scriptEntry)) {
		config.serverReadyAction = {
			pattern: viteUrlPattern(pkg, scriptEntry, otherPorts),
			uriFormat: '%s',
			action: 'debugWithChrome',
			webRoot: pkg.dir,
			killOnServerStop: true
		};
	}
	return config;
}

function groupCompound(name, memberNames) {
	return {
		name,
		configurations: memberNames,
		stopAll: true,
		presentation: { group: 'services' },
		[CONFIG_MARKER]: true
	};
}

module.exports = { CONFIG_MARKER, scriptDebugConfig, groupCompound, isViteDevScript, certainVitePort, printsLocalUrl, runCommandScript };
