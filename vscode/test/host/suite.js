const vscode = require('vscode');
const fs = require('fs');
const path = require('path');
const childProcess = require('child_process');

const RESULT_FILE = process.env.HOST_RESULT_FILE;
const results = [];

function record(name, ok, detail) {
	results.push({ name, ok: Boolean(ok), detail: detail === undefined ? undefined : String(detail) });
	fs.writeFileSync(RESULT_FILE, JSON.stringify(results, null, 1));
}

function sleep(ms) {
	return new Promise((resolve) => setTimeout(resolve, ms));
}

async function waitFor(probe, timeoutMs, intervalMs = 200) {
	const end = Date.now() + timeoutMs;
	let value;
	while (Date.now() < end) {
		value = await probe();
		if (value) return value;
		await sleep(intervalMs);
	}
	return value;
}

async function type(text) {
	for (const char of text) {
		await vscode.commands.executeCommand('type', { text: char });
		await sleep(60);
	}
}

function readJsonFile(file) {
	return JSON.parse(fs.readFileSync(file, 'utf8'));
}

function knownExtensionSettingKeys() {
	const keys = new Set();
	for (const extension of vscode.extensions.all) {
		const contributed = extension.packageJSON.contributes && extension.packageJSON.contributes.configuration;
		for (const block of [].concat(contributed || [])) {
			Object.keys(block.properties || {}).forEach((key) => keys.add(key));
		}
	}
	return keys;
}

const CAPS_LOCK_KEY = '[CapsLock]';

function checkSettings() {
	const repoSettings = readJsonFile(process.env.REPO_SETTINGS);
	const extensionKeys = knownExtensionSettingKeys();
	const configuration = vscode.workspace.getConfiguration();
	const unknown = Object.keys(repoSettings).filter((key) => {
		if (key.startsWith('[')) return false;
		if (extensionKeys.has(key)) return false;
		const inspected = configuration.inspect(key);
		return !inspected || inspected.defaultValue === undefined;
	});
	record('every repo setting is a known VS Code or extension setting', unknown.length === 0, unknown.join(', '));
	record('inline debug values are on', configuration.get('debug.inlineValues') === 'on', configuration.get('debug.inlineValues'));
	record('Copilot and chat AI features are off', configuration.get('chat.disableAIFeatures') === true);
	const todoTreeRipgrep = configuration.get('todo-tree.ripgrep.ripgrep');
	record('Todo Tree is given a ripgrep that exists', Boolean(todoTreeRipgrep) && fs.existsSync(todoTreeRipgrep), todoTreeRipgrep);
}

function checkExtensions() {
	const expected = (process.env.EXPECTED_EXTENSIONS || '').split(',').filter(Boolean);
	const missing = expected.filter((id) => !vscode.extensions.getExtension(id));
	record('every extension in extensions.txt is installed', missing.length === 0, missing.join(', '));
	record('the local Services extension is installed', Boolean(vscode.extensions.getExtension('sodre.jb-services')));
}

async function runNeovimLua(code) {
	const out = path.join(process.env.WORK_DIR, `nvim-${Date.now()}.json`);
	const lua = `local ok, value = pcall(function() ${code} end); local f = io.open(${JSON.stringify(out)}, 'w'); f:write(vim.json.encode({ ok = ok, value = value })); f:close()`;
	await vscode.commands.executeCommand('vscode-neovim.lua', lua);
	const result = await waitFor(() => fs.existsSync(out) && readJsonFile(out), 5000);
	return result || { ok: false, value: 'no result' };
}

async function checkNeovim(editor) {
	const loaded = await runNeovimLua(`
		local plugins = require('lazy.core.config').plugins
		local state = {}
		for _, name in ipairs({ 'nvim-tree.lua', 'telescope.nvim', 'onedark.nvim', 'blink.cmp', 'vim-surround' }) do
			state[name] = plugins[name] ~= nil and plugins[name]._.loaded ~= nil
		end
		state.vscode = vim.g.vscode ~= nil and vim.g.vscode ~= false and vim.g.vscode ~= 0
		state.errmsg = vim.v.errmsg
		return state`);
	const state = loaded.value || {};
	record('Neovim inside VS Code has vim.g.vscode set', loaded.ok && state.vscode === true, JSON.stringify(loaded));
	record('terminal-only plugins are not loaded inside VS Code', state['nvim-tree.lua'] === false && state['telescope.nvim'] === false && state['onedark.nvim'] === false && state['blink.cmp'] === false, JSON.stringify(state));
	record('shared plugins are loaded inside VS Code', state['vim-surround'] === true, JSON.stringify(state));
	record('Neovim inside VS Code started without an error message', state.errmsg === '', state.errmsg);

	const doc = editor.document;
	async function placeCursor(line, character) {
		await vscode.commands.executeCommand('vscode-neovim.escape');
		await type(`${line + 1}G0`);
		if (character) await type(`${character}l`);
		const reached = await waitFor(() => editor.selection.active.line === line && editor.selection.active.character === (character || 0), 3000);
		if (!reached) {
			throw new Error(`cursor did not reach ${line}:${character || 0}, it is at ${editor.selection.active.line}:${editor.selection.active.character}`);
		}
	}

	await placeCursor(8, 0);
	record('typed Vim motions move the VS Code cursor', true);
	await type('vaf');
	const methodSelected = await waitFor(() => editor.selection.start.line === 7 && editor.selection.end.line >= 10, 8000);
	record('vaf in VS Code selects the method around the cursor', methodSelected, `${editor.selection.start.line}-${editor.selection.end.line}`);
	await vscode.commands.executeCommand('vscode-neovim.escape');

	await placeCursor(8, 0);
	await type('vif');
	const bodySelected = await waitFor(() => editor.selection.start.line === 8 && editor.selection.end.line === 9, 8000);
	record('vif in VS Code selects the method body', bodySelected, `${editor.selection.start.line}-${editor.selection.end.line}`);
	await vscode.commands.executeCommand('vscode-neovim.escape');

	await placeCursor(0, 0);
	await type('ma');
	await placeCursor(15, 0);
	await type('à');
	const jumped = await waitFor(() => editor.selection.active.line === 0, 3000);
	record('dead-key map à jumps back to mark a', jumped, editor.selection.active.line);

	const line = doc.lineAt(14).text;
	await placeCursor(14, line.indexOf('total'));
	await type('i');
	await vscode.commands.executeCommand('vscode-neovim.send', '<C-w>');
	await sleep(400);
	await type('X');
	const edited = await waitFor(() => doc.lineAt(14).text.includes('totalX'), 3000);
	record('insert-mode Ctrl+W moves to the end of the word', edited, doc.lineAt(14).text);
	await vscode.commands.executeCommand('vscode-neovim.escape');
	await type('u');
	await waitFor(() => !doc.lineAt(14).text.includes('totalX'), 3000);
	record('insert-mode <C-w> sent to Neovim leaves the editor open (the keys suite presses the real key)', vscode.window.visibleTextEditors.some((visible) => visible.document === doc));
}

function rootName(session) {
	let current = session;
	while (current.parentSession) current = current.parentSession;
	return current.name;
}

async function checkServices(folder) {
	const services = vscode.extensions.getExtension('sodre.jb-services');
	const api = await services.activate();
	api.refresh();
	const names = api.items().map((item) => item.name);
	const wanted = ['api › start:dev', 'worker › start', 'web › dev', '@fixture/shared › test'];
	record('Services lists the scripts of every workspace package', wanted.every((name) => names.includes(name)), names.join(' | '));

	const source = await api.createGroup('backend', ['api › start:dev', 'worker › start']);
	const root = folder.uri.fsPath;
	const exclude = fs.readFileSync(path.join(root, '.git', 'info', 'exclude'), 'utf8');
	const status = childProcess.execFileSync('git', ['-C', root, 'status', '--porcelain'], { encoding: 'utf8' });
	record('a new group is saved in .vscode/launch.json', source === 'launch' && fs.existsSync(path.join(root, '.vscode', 'launch.json')), source);
	record('the group file is hidden from git', /\/\.vscode\/launch\.json/.test(exclude) && status.trim() === '', status);

	const apiFile = vscode.Uri.file(path.join(root, 'apps', 'api', 'src', 'main.js'));
	const workerFile = vscode.Uri.file(path.join(root, 'apps', 'worker', 'src', 'worker.js'));
	vscode.debug.addBreakpoints([
		new vscode.SourceBreakpoint(new vscode.Location(apiFile, new vscode.Position(5, 0))),
		new vscode.SourceBreakpoint(new vscode.Location(workerFile, new vscode.Position(4, 0)))
	]);
	const stopped = new Map();
	const tracker = vscode.debug.registerDebugAdapterTrackerFactory('*', {
		createDebugAdapterTracker(session) {
			return {
				onDidSendMessage(message) {
					if (message.type === 'event' && message.event === 'stopped') {
						stopped.set(rootName(session), session);
					}
				}
			};
		}
	});

	const started = await api.start('backend');
	record('starting the group returns true', started === true, started);
	const bothRunning = await waitFor(() => api.runningNames().includes('api › start:dev') && api.runningNames().includes('worker › start'), 30000);
	record('both group members show as running', bothRunning, api.runningNames().join(', '));
	record('the status bar counts the running services', /2 running/.test(api.statusBarText()), api.statusBarText());
	const bothStopped = await waitFor(() => stopped.has('api › start:dev') && stopped.has('worker › start'), 60000);
	record('a breakpoint is hit in both apps at the same time', bothStopped, [...stopped.keys()].join(', '));

	const envFile = path.join(root, 'apps', 'worker', 'env.txt');
	const envValue = await waitFor(() => fs.existsSync(envFile) && fs.readFileSync(envFile, 'utf8'), 10000);
	record('the Temporal worker gets TEMPORAL_DEBUG=1', envValue === '1', envValue);

	vscode.debug.removeBreakpoints(vscode.debug.breakpoints);
	for (const session of stopped.values()) {
		await session.customRequest('continue', { threadId: 0 }).catch(() => undefined);
	}
	await api.stop('backend');
	const allStopped = await waitFor(() => api.runningNames().length === 0, 20000);
	record('stopping the group ends both sessions', allStopped, api.runningNames().join(', '));
	tracker.dispose();

	await api.start('api › start:dev', true);
	await waitFor(() => api.runningNames().includes('api › start:dev'), 30000);
	const sessionBefore = api.sessionId('api › start:dev');
	const restartResult = await api.restart('api › start:dev');
	const restarted = await waitFor(() => {
		const sessionAfter = api.sessionId('api › start:dev');
		return sessionAfter !== undefined && sessionAfter !== sessionBefore && api.runningModes()['api › start:dev'] === true;
	}, 30000);
	record('restart starts a new session and keeps Run without debugging', restartResult === true && sessionBefore !== undefined && restarted, `before=${sessionBefore} after=${api.sessionId('api › start:dev')} result=${restartResult} ${JSON.stringify(api.runningModes())}`);

	const service = 'api › start:dev';
	const sessionRunning = api.sessionId(service);
	let startEvents = 0;
	let startedConfiguration = {};
	const startListener = vscode.debug.onDidStartDebugSession((session) => {
		if (session.parentSession || session.name !== service) return;
		startEvents += 1;
		startedConfiguration = session.configuration;
	});
	await api.start(service);
	await sleep(1500);
	record('starting a running service again starts nothing', startEvents === 0 && sessionRunning !== undefined && api.sessionId(service) === sessionRunning, `events=${startEvents} before=${sessionRunning} after=${api.sessionId(service)}`);
	await api.stop(service);
	await waitFor(() => api.sessionId(service) === undefined, 20000);
	startEvents = 0;
	await Promise.all([api.start(service, true), api.start(service, true)]);
	await waitFor(() => api.sessionId(service) !== undefined, 30000);
	const sessionStarted = api.sessionId(service);
	await sleep(1500);
	startListener.dispose();
	record('two starts at the same time start one session', startEvents === 1 && sessionStarted !== undefined && api.sessionId(service) === sessionStarted, `events=${startEvents} first=${sessionStarted} last=${api.sessionId(service)}`);

	const { jbServices, cwd, command } = startedConfiguration;
	record('a running script session keeps the values the panel finds it by', jbServices === true && cwd === path.join(root, 'apps', 'api') && command === 'pnpm run start:dev', JSON.stringify({ jbServices, cwd, command }));
	await api.stop(service);
	await waitFor(() => api.runningNames().length === 0, 20000);
	const interruptedStart = api.start('backend');
	await api.stop('backend');
	await interruptedStart;
	await sleep(3000);
	const stayedStopped = await waitFor(() => api.runningNames().length === 0 && !vscode.debug.activeDebugSession, 20000);
	record('stopping a group while it starts leaves nothing running', stayedStopped, api.runningNames().join(', '));

	const unknownError = await api.start('no such service').then(() => undefined, (error) => error.message);
	record('the test API names an unknown service in its error', /no such service/.test(unknownError || ''), unknownError);
	await api.start('backend');
	await waitFor(() => api.runningNames().length >= 2, 30000);
	await api.stopAll();
	const stopAllWorked = await waitFor(() => api.runningNames().length === 0, 20000);
	record('Stop all ends every running service', stopAllWorked, api.runningNames().join(', '));

	record('the status bar item is shown while the folder has services', api.statusBarVisible() === true);
	const launchFile = path.join(root, '.vscode', 'launch.json');
	const goodLaunch = fs.readFileSync(launchFile, 'utf8');
	const errorsBefore = api.errors();
	fs.writeFileSync(launchFile, '{ "configurations": [');
	api.refresh();
	const errorsWhileBroken = api.errors();
	fs.writeFileSync(launchFile, goodLaunch);
	api.refresh();
	record('a broken launch.json is reported until it is repaired', errorsBefore.length === 0 && errorsWhileBroken.some((message) => message.includes('launch.json')) && api.errors().length === 0, JSON.stringify({ errorsBefore, errorsWhileBroken, errorsAfter: api.errors() }));

	await api.deleteGroup('backend');
	const launchAfterDelete = JSON.parse(fs.readFileSync(path.join(root, '.vscode', 'launch.json'), 'utf8'));
	record('deleting the group removes it and its member configurations', launchAfterDelete.compounds.length === 0 && launchAfterDelete.configurations.length === 0, JSON.stringify(launchAfterDelete));
}

function parseJsonWithComments(text) {
	return JSON.parse(text.replace(/^\s*\/\/.*$/gm, '').replace(/,(\s*[\]}])/g, '$1'));
}

async function checkCapsLockTwins() {
	await vscode.commands.executeCommand('workbench.action.openDefaultKeybindingsFile');
	const defaults = await waitFor(() => {
		const editor = vscode.window.activeTextEditor;
		return editor && editor.document.uri.scheme === 'vscode' && editor.document.getText();
	}, 10000);
	await vscode.commands.executeCommand('workbench.action.closeActiveEditor');
	const escapeBindings = parseJsonWithComments(defaults).filter((binding) => binding.key === 'escape');
	fs.writeFileSync(path.join(path.dirname(RESULT_FILE), 'default-escape-keybindings.json'), JSON.stringify(escapeBindings, null, 1));
	const repoBindings = parseJsonWithComments(fs.readFileSync(path.join(path.dirname(process.env.REPO_SETTINGS), 'keybindings.json'), 'utf8'));
	const { twinWhen } = await import('../caps-lock-twins.mjs');
	const twins = new Set(repoBindings.filter((binding) => binding.key === CAPS_LOCK_KEY).map((binding) => `${binding.command}|${binding.when || ''}`));
	const missing = escapeBindings.filter((binding) => !twins.has(`${binding.command}|${twinWhen(binding.when)}`));
	record('every default Escape shortcut has a Caps Lock twin', escapeBindings.length > 0 && missing.length === 0, `${escapeBindings.length} Escape shortcuts; ${missing.length} missing (${missing.map((binding) => binding.command).join(', ')}). Fix: node vscode/test/caps-lock-twins.mjs ${path.join(path.dirname(RESULT_FILE), 'default-escape-keybindings.json')}`);
}

async function checkSettingsSymlink() {
	const settingsFile = process.env.USER_SETTINGS_FILE;
	const before = fs.lstatSync(settingsFile).isSymbolicLink();
	await vscode.workspace.getConfiguration('editor').update('fontSize', 15, vscode.ConfigurationTarget.Global);
	await sleep(1000);
	const after = fs.lstatSync(settingsFile).isSymbolicLink();
	const target = readJsonFile(fs.realpathSync(settingsFile));
	record('saving a setting from VS Code keeps the linked settings.json a link', before && after && target['editor.fontSize'] === 15, `before=${before} after=${after} fontSize=${target['editor.fontSize']}`);
	await vscode.workspace.getConfiguration('editor').update('fontSize', undefined, vscode.ConfigurationTarget.Global);
}

exports.run = async function run() {
	try {
		const folder = vscode.workspace.workspaceFolders[0];
		checkSettings();
		checkExtensions();
		const neovim = vscode.extensions.getExtension('asvetliakov.vscode-neovim');
		await neovim.activate();
		const sample = vscode.Uri.file(path.join(folder.uri.fsPath, 'packages', 'shared', 'src', 'sample.ts'));
		await sleep(4000);
		await vscode.commands.executeCommand('workbench.action.closeAllEditors');
		const doc = await vscode.workspace.openTextDocument(sample);
		const editor = await vscode.window.showTextDocument(doc);
		const symbols = await waitFor(async () => {
			const found = await vscode.commands.executeCommand('vscode.executeDocumentSymbolProvider', sample);
			return found && found.length ? found : undefined;
		}, 30000, 500);
		record('the TypeScript server reports symbols for the sample file', Boolean(symbols));
		await sleep(2000);
		record('the sample file is the active editor', vscode.window.activeTextEditor === editor, vscode.window.tabGroups.activeTabGroup.tabs.map((tab) => tab.label).join(', '));
		await checkNeovim(editor).catch((error) => record('Vim checks ran to the end', false, error.message));
		await checkServices(folder);
		await checkSettingsSymlink();
		if (process.platform === 'linux') await checkCapsLockTwins();
	} catch (error) {
		record('suite finished without an exception', false, error && error.stack);
		return;
	}
	record('suite finished without an exception', true);
};
