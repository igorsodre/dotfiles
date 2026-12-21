const CONFIG_MARKER = 'jbServices';

function scriptConfigName(pkg, script) {
	return `${pkg.name} › ${script}`;
}

function isViteDevScript(pkg, scriptEntry) {
	return pkg.isVite && /(^|\s)vite(\s+(dev|serve))?(\s|$)/.test(scriptEntry.command) && !/\bbuild\b|\bpreview\b/.test(scriptEntry.command);
}

function shellQuote(word) {
	return /^[\w:.@/+-]+$/.test(word) ? word : `'${word.replace(/'/g, `'\\''`)}'`;
}

// Vite prints "Local:" only for its own dev server, so another service's URL in the same terminal output cannot open Chrome.
// The port is left open because Vite moves to the next free port when the configured one is busy.
const VITE_URL_PATTERN = 'Local:\\s+(https?://(?:localhost|127\\.0\\.0\\.1):[0-9]+/?\\S*)';

function scriptDebugConfig(pkg, scriptEntry, packageManager) {
	const config = {
		type: 'node-terminal',
		request: 'launch',
		name: scriptConfigName(pkg, scriptEntry.script),
		command: `${packageManager} run ${shellQuote(scriptEntry.script)}`,
		cwd: pkg.dir,
		autoAttachSmartPattern: ['${workspaceFolder}/**', '!**/node_modules/**', '**/$KNOWN_TOOLS$/**'],
		skipFiles: ['<node_internals>/**'],
		[CONFIG_MARKER]: true
	};
	if (pkg.isTemporalWorker) {
		config.env = { TEMPORAL_DEBUG: '1' };
	}
	if (isViteDevScript(pkg, scriptEntry)) {
		config.serverReadyAction = {
			pattern: VITE_URL_PATTERN,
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

module.exports = { CONFIG_MARKER, scriptConfigName, scriptDebugConfig, groupCompound, isViteDevScript, VITE_URL_PATTERN };
