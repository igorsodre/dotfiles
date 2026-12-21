const vscode = require('vscode');
const { discoverPackages, detectPackageManager } = require('./lib/discovery');
const { CONFIG_MARKER, scriptDebugConfig, groupCompound } = require('./lib/configs');
const { readLaunch, prepareLaunchFile, ownershipProblem, writeGroup, removeGroup } = require('./lib/launchFile');

const STORAGE_KEY = 'jbServices.groups';
const STOP_TIMEOUT_MS = 10000;

function createState(context) {
	return {
		context,
		folders: [],
		running: new Map(),
		modes: new Map(),
		starting: new Set(),
		emitter: new vscode.EventEmitter(),
		output: vscode.window.createOutputChannel('Services')
	};
}

function sessionKey(folder, name) {
	return `${folder ? folder.uri.toString() : ''}::${name}`;
}

function storedGroups(state, folder) {
	const all = state.context.workspaceState.get(STORAGE_KEY, {});
	return all[folder.uri.toString()] || [];
}

async function saveStoredGroups(state, folder, groups) {
	const all = state.context.workspaceState.get(STORAGE_KEY, {});
	all[folder.uri.toString()] = groups;
	await state.context.workspaceState.update(STORAGE_KEY, all);
}

function memberName(member) {
	if (typeof member === 'string') return member;
	return member && typeof member.name === 'string' ? member.name : undefined;
}

function loadFolder(state, folder) {
	const root = folder.uri.fsPath;
	const packageManager = detectPackageManager(root);
	const packages = discoverPackages(root);
	let launch = { configurations: [], compounds: [] };
	try {
		launch = readLaunch(root);
	} catch (error) {
		state.output.appendLine(`Could not read ${root}/.vscode/launch.json: ${error.message}`);
		vscode.window.showWarningMessage(`Services: .vscode/launch.json in ${folder.name} could not be read, so its configurations are not listed.`, 'Show log').then((choice) => {
			if (choice) state.output.show();
		});
	}
	const scripts = [];
	for (const pkg of packages) {
		for (const entry of pkg.scripts) {
			const config = scriptDebugConfig(pkg, entry, packageManager);
			scripts.push({ kind: 'script', folder, pkg, entry, name: config.name, config, id: `script::${pkg.dir}::${entry.script}` });
		}
	}
	const launchGroups = launch.compounds
		.filter((compound) => typeof compound.name === 'string')
		.map((compound, index) => ({
			kind: 'group',
			folder,
			name: compound.name,
			members: (Array.isArray(compound.configurations) ? compound.configurations : []).map(memberName).filter(Boolean),
			source: 'launch',
			ownGroup: Boolean(compound[CONFIG_MARKER]),
			id: `launch-group::${index}::${compound.name}`
		}));
	const groups = [
		...launchGroups,
		...storedGroups(state, folder).map((group) => ({ kind: 'group', folder, name: group.name, members: group.members, source: 'storage', ownGroup: true, id: `stored-group::${group.name}` }))
	];
	const configs = launch.configurations
		.filter((config) => !config[CONFIG_MARKER] && typeof config.name === 'string')
		.map((config, index) => ({ kind: 'config', folder, name: config.name, id: `config::${index}::${config.name}` }));
	return { folder, packages, scripts, groups, configs };
}

function refresh(state) {
	state.folders = (vscode.workspace.workspaceFolders || []).map((folder) => {
		try {
			return loadFolder(state, folder);
		} catch (error) {
			state.output.appendLine(`Could not load ${folder.uri.fsPath}: ${error.stack || error}`);
			return { folder, packages: [], scripts: [], groups: [], configs: [] };
		}
	});
	state.emitter.fire();
	updateStatusBar(state);
}

function allItems(state) {
	return state.folders.flatMap((entry) => [...entry.groups, ...entry.scripts, ...entry.configs]);
}

function findItem(state, name) {
	return allItems(state).find((item) => item.name === name);
}

function memberKeys(item) {
	const names = item.kind === 'group' ? item.members : [item.name];
	return names.map((name) => sessionKey(item.folder, name));
}

function runningCount(state, item) {
	return memberKeys(item).filter((key) => state.running.has(key)).length;
}

function isRunning(state, item) {
	return runningCount(state, item) > 0;
}

function folderEntryOf(state, folder) {
	return state.folders.find((entry) => entry.folder.uri.toString() === folder.uri.toString());
}

function memberConfig(state, folderEntry, name) {
	const script = folderEntry && folderEntry.scripts.find((item) => item.name === name);
	return script ? script.config : undefined;
}

function reportStartFailure(state, item, reason) {
	state.output.appendLine(`Start of "${item.name}" failed: ${reason}`);
	vscode.window.showErrorMessage(`Could not start "${item.name}". ${reason}`, 'Show log').then((choice) => {
		if (choice) state.output.show();
	});
}

async function startOne(state, folder, target, name, noDebug) {
	const key = sessionKey(folder, name);
	if (state.running.has(key) || state.starting.has(key)) {
		vscode.window.showInformationMessage(`"${name}" is already running.`);
		return true;
	}
	state.starting.add(key);
	try {
		return await vscode.debug.startDebugging(folder, target, { noDebug: Boolean(noDebug) });
	} finally {
		state.starting.delete(key);
	}
}

function startTarget(state, item, name) {
	return memberConfig(state, folderEntryOf(state, item.folder), name) || name;
}

async function startMembers(state, item, names, noDebugOf) {
	let started = true;
	for (const name of names) {
		started = (await startOne(state, item.folder, startTarget(state, item, name), name, noDebugOf(name))) && started;
	}
	return started;
}

async function startItem(state, item, noDebug) {
	try {
		let started;
		const runningMembers = item.kind === 'group' ? item.members.filter((name) => state.running.has(sessionKey(item.folder, name))) : [];
		if (runningMembers.length) {
			started = await startMembers(state, item, item.members.filter((name) => !runningMembers.includes(name)), () => noDebug);
		} else if (item.kind === 'script') {
			started = await startOne(state, item.folder, item.config, item.name, noDebug);
		} else if (item.kind === 'config' || (item.kind === 'group' && !item.ownGroup)) {
			started = await vscode.debug.startDebugging(item.folder, item.name, { noDebug: Boolean(noDebug) });
		} else {
			const folderEntry = folderEntryOf(state, item.folder);
			const missing = item.members.filter((member) => !memberConfig(state, folderEntry, member) && !folderEntry.configs.some((config) => config.name === member));
			if (missing.length) {
				reportStartFailure(state, item, `These members no longer exist: ${missing.join(', ')}.`);
			}
			started = await startMembers(state, item, item.members.filter((name) => !missing.includes(name)), () => noDebug);
		}
		if (!started) {
			reportStartFailure(state, item, 'VS Code did not start the debug session (a pre-launch task failed or the start was cancelled).');
		}
		return started;
	} catch (error) {
		reportStartFailure(state, item, error.message);
		state.output.appendLine(String(error.stack || error));
		return false;
	}
}

function sessionsOf(state, item) {
	return memberKeys(item).map((key) => state.running.get(key)).filter(Boolean);
}

function waitForTermination(session) {
	return new Promise((resolve) => {
		const subscription = vscode.debug.onDidTerminateDebugSession((ended) => {
			if (ended.id === session.id) finish();
		});
		const timer = setTimeout(finish, STOP_TIMEOUT_MS);
		function finish() {
			clearTimeout(timer);
			subscription.dispose();
			resolve();
		}
	});
}

async function stopItem(state, item) {
	const sessions = sessionsOf(state, item);
	await Promise.all(
		sessions.map((session) => {
			const ended = waitForTermination(session);
			Promise.resolve(vscode.debug.stopDebugging(session)).catch((error) => state.output.appendLine(`Stop of "${session.name}" failed: ${error.message}`));
			return ended;
		})
	);
}

async function restartItem(state, item) {
	const names = item.kind === 'group' ? item.members : [item.name];
	const previous = names.filter((name) => state.running.has(sessionKey(item.folder, name)));
	if (!previous.length) {
		return startItem(state, item, false);
	}
	const modes = new Map(previous.map((name) => [name, Boolean(state.modes.get(sessionKey(item.folder, name)))]));
	await stopItem(state, item);
	const stillRunning = previous.filter((name) => state.running.has(sessionKey(item.folder, name)));
	if (stillRunning.length) {
		vscode.window.showWarningMessage(`Not restarted: ${stillRunning.join(', ')} did not stop within ${STOP_TIMEOUT_MS / 1000} seconds.`);
		return false;
	}
	return startMembers(state, item, previous, (name) => modes.get(name));
}

async function createGroup(state, folder, name, memberNames) {
	const folderEntry = folderEntryOf(state, folder);
	let blocker;
	try {
		blocker = prepareLaunchFile(folder.uri.fsPath);
		if (!blocker) {
			const configs = memberNames.map((member) => memberConfig(state, folderEntry, member)).filter(Boolean);
			writeGroup(folder.uri.fsPath, groupCompound(name, memberNames), configs);
		}
	} catch (error) {
		blocker = `writing .vscode/launch.json failed (${error.message})`;
	}
	if (!blocker) {
		refresh(state);
		return 'launch';
	}
	state.output.appendLine(`Group "${name}" kept in VS Code storage: ${blocker}`);
	const groups = storedGroups(state, folder).filter((group) => group.name !== name);
	groups.push({ name, members: memberNames });
	await saveStoredGroups(state, folder, groups);
	refresh(state);
	return 'storage';
}

async function deleteGroup(state, item) {
	if (item.source === 'launch') {
		const problem = item.ownGroup ? ownershipProblem(item.folder.uri.fsPath) : 'it is your own compound';
		if (problem) {
			vscode.window.showInformationMessage(`"${item.name}" is in .vscode/launch.json and is left as it is: ${problem}. Edit the file to remove it.`);
			return false;
		}
		removeGroup(item.folder.uri.fsPath, item.name);
	} else {
		await saveStoredGroups(state, item.folder, storedGroups(state, item.folder).filter((group) => group.name !== item.name));
	}
	refresh(state);
	return true;
}

function itemIcon(state, item) {
	if (item.kind === 'group') return new vscode.ThemeIcon('layers', isRunning(state, item) ? new vscode.ThemeColor('debugIcon.startForeground') : undefined);
	return isRunning(state, item)
		? new vscode.ThemeIcon('circle-filled', new vscode.ThemeColor('debugIcon.startForeground'))
		: new vscode.ThemeIcon('circle-outline');
}

function contextKind(item) {
	if (item.kind === 'group') return item.source === 'launch' && !item.ownGroup ? 'compound' : 'group';
	return item.kind;
}

function treeItem(state, node) {
	if (node.kind === 'folder' || node.kind === 'section' || node.kind === 'package') {
		const item = new vscode.TreeItem(node.label, vscode.TreeItemCollapsibleState.Expanded);
		item.id = node.id;
		item.description = node.description;
		item.iconPath = new vscode.ThemeIcon(node.kind === 'package' ? 'package' : node.kind === 'folder' ? 'root-folder' : 'list-tree');
		item.contextValue = node.kind;
		return item;
	}
	const item = new vscode.TreeItem(node.kind === 'script' ? node.entry.script : node.name, vscode.TreeItemCollapsibleState.None);
	item.id = `${node.folder.uri.toString()}::${node.id}`;
	item.iconPath = itemIcon(state, node);
	const count = runningCount(state, node);
	const total = node.kind === 'group' ? node.members.length : 1;
	const status = count === 0 ? 'stopped' : count < total ? 'partial' : 'running';
	item.contextValue = `${contextKind(node)}.${status}`;
	if (node.kind === 'group') {
		item.description = `${count}/${node.members.length} running${node.source === 'storage' ? ' · stored in VS Code' : ''}`;
		item.tooltip = node.members.join('\n');
	} else if (node.kind === 'script') {
		item.description = node.entry.command;
		item.tooltip = node.config.command;
	}
	return item;
}

function children(state, node) {
	const multi = state.folders.length > 1;
	if (!node) {
		if (multi) {
			return state.folders.map((entry) => ({ kind: 'folder', id: entry.folder.uri.toString(), label: entry.folder.name, entry }));
		}
		return state.folders.length ? folderChildren(state.folders[0]) : [];
	}
	if (node.kind === 'folder') return folderChildren(node.entry);
	if (node.kind === 'section') return node.items;
	if (node.kind === 'package') return node.items;
	return [];
}

function folderChildren(entry) {
	const nodes = [];
	const base = entry.folder.uri.toString();
	if (entry.groups.length) nodes.push({ kind: 'section', id: `${base}::groups`, label: 'Groups', items: entry.groups });
	for (const pkg of entry.packages) {
		const items = entry.scripts.filter((script) => script.pkg === pkg);
		if (items.length) nodes.push({ kind: 'package', id: `${base}::pkg::${pkg.dir}`, label: pkg.name, description: pkg.relativeDir, items });
	}
	if (entry.configs.length) nodes.push({ kind: 'section', id: `${base}::launch`, label: 'launch.json', items: entry.configs });
	return nodes;
}

function knownSessionNames(state) {
	const known = new Set(allItems(state).filter((item) => item.kind !== 'group').map((item) => sessionKey(item.folder, item.name)));
	return [...state.running.keys()].filter((key) => known.has(key)).map((key) => state.running.get(key).name);
}

function updateStatusBar(state) {
	const names = knownSessionNames(state);
	state.statusBar.text = names.length ? `$(debug-alt) ${names.length} running` : '$(debug-alt) Services';
	state.statusBar.tooltip = names.length ? names.join('\n') : 'Pick a service to debug';
}

function updateView(state) {
	if (!state.view) return;
	if (!(vscode.workspace.workspaceFolders || []).length) {
		state.view.message = 'Open a folder to see its services.';
	} else if (!allItems(state).length) {
		state.view.message = 'No package scripts or launch configurations found.';
	} else {
		state.view.message = undefined;
	}
}

async function pickItem(state, placeHolder, filter) {
	const items = allItems(state).filter(filter || (() => true));
	const multi = state.folders.length > 1;
	const picked = await vscode.window.showQuickPick(
		items.map((item) => ({
			label: `${isRunning(state, item) ? '$(circle-filled)' : '$(circle-outline)'} ${item.name}`,
			description: [multi ? item.folder.name : '', item.kind === 'group' ? 'group' : item.kind === 'config' ? 'launch.json' : item.entry.command].filter(Boolean).join(' · '),
			item
		})),
		{ placeHolder, matchOnDescription: true }
	);
	return picked && picked.item;
}

function validateGroupName(entry, value) {
	const name = value.trim();
	if (!name) return 'Give the group a name.';
	const taken = [...entry.groups, ...entry.scripts, ...entry.configs].some((item) => item.name === name);
	return taken ? `"${name}" is already used by a group, script or launch configuration.` : undefined;
}

async function newGroupFlow(state) {
	const folder = state.folders.length === 1 ? state.folders[0].folder : await vscode.window.showWorkspaceFolderPick();
	if (!folder) return;
	const entry = folderEntryOf(state, folder);
	const choices = [...entry.scripts, ...entry.configs];
	if (!choices.length) {
		vscode.window.showInformationMessage('This folder has no package scripts or launch configurations to group.');
		return;
	}
	const members = await vscode.window.showQuickPick(
		choices.map((item) => ({ label: item.name, description: item.kind === 'script' ? item.entry.command : 'launch.json', item })),
		{ canPickMany: true, placeHolder: 'Services to start together' }
	);
	if (!members || !members.length) return;
	const name = await vscode.window.showInputBox({
		prompt: 'Group name',
		value: members.map((member) => (member.item.pkg ? member.item.pkg.name : member.item.name)).join(' + '),
		validateInput: (value) => validateGroupName(entry, value)
	});
	if (!name) return;
	const source = await createGroup(state, folder, name.trim(), members.map((member) => member.item.name));
	if (source === 'storage') {
		vscode.window.showInformationMessage(`Group "${name.trim()}" is stored in VS Code, not in .vscode/launch.json. The Services log says why.`, 'Show log').then((choice) => {
			if (choice) state.output.show();
		});
	}
}

function trackSessions(state, context) {
	context.subscriptions.push(
		vscode.debug.onDidStartDebugSession((session) => {
			if (session.parentSession) return;
			const key = sessionKey(session.workspaceFolder, session.name);
			state.running.set(key, session);
			state.modes.set(key, Boolean(session.configuration && session.configuration.noDebug));
			state.emitter.fire();
			updateStatusBar(state);
		}),
		vscode.debug.onDidTerminateDebugSession((session) => {
			const key = sessionKey(session.workspaceFolder, session.name);
			if (state.running.get(key) === session) {
				state.running.delete(key);
				state.modes.delete(key);
				state.emitter.fire();
				updateStatusBar(state);
			}
		})
	);
}

function stopAll() {
	return vscode.debug.stopDebugging();
}

function registerCommands(state, context) {
	function withItem(handler) {
		return async (node) => {
			const item = node || (await pickItem(state, 'Pick a service'));
			if (item) return handler(item);
		};
	}
	const commands = {
		'jbServices.refresh': () => refresh(state),
		'jbServices.debug': withItem((item) => startItem(state, item, false)),
		'jbServices.run': withItem((item) => startItem(state, item, true)),
		'jbServices.stop': withItem((item) => stopItem(state, item)),
		'jbServices.restart': withItem((item) => restartItem(state, item)),
		'jbServices.stopAll': stopAll,
		'jbServices.newGroup': () => newGroupFlow(state),
		'jbServices.deleteGroup': withItem((item) => item.kind === 'group' && deleteGroup(state, item)),
		'jbServices.focusCallStack': () => vscode.commands.executeCommand('workbench.debug.action.focusCallStackView'),
		'jbServices.pick': async () => {
			const item = await pickItem(state, 'Debug a service');
			if (item) return startItem(state, item, false);
		}
	};
	for (const [id, handler] of Object.entries(commands)) {
		context.subscriptions.push(vscode.commands.registerCommand(id, handler));
	}
}

function watchFiles(state, context) {
	let timer;
	function schedule(uri) {
		if (uri && /[\\/]node_modules[\\/]/.test(uri.fsPath)) return;
		clearTimeout(timer);
		timer = setTimeout(() => refresh(state), 500);
	}
	const watcher = vscode.workspace.createFileSystemWatcher('**/{package.json,pnpm-workspace.yaml,launch.json}');
	watcher.onDidChange(schedule);
	watcher.onDidCreate(schedule);
	watcher.onDidDelete(schedule);
	context.subscriptions.push(watcher, vscode.workspace.onDidChangeWorkspaceFolders(() => schedule()), { dispose: () => clearTimeout(timer) });
}

function activate(context) {
	const state = createState(context);
	state.statusBar = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 100);
	state.statusBar.command = 'jbServices.pick';
	state.statusBar.show();
	const provider = {
		onDidChangeTreeData: state.emitter.event,
		getTreeItem: (node) => treeItem(state, node),
		getChildren: (node) => children(state, node)
	};
	state.view = vscode.window.createTreeView('jbServices.tree', { treeDataProvider: provider, showCollapseAll: true });
	context.subscriptions.push(state.statusBar, state.view, state.output, state.emitter, state.emitter.event(() => updateView(state)));
	trackSessions(state, context);
	registerCommands(state, context);
	watchFiles(state, context);
	refresh(state);

	return {
		refresh: () => refresh(state),
		items: () => allItems(state).map((item) => ({ kind: item.kind, name: item.name, source: item.source, config: item.config })),
		start: (name, noDebug) => startItem(state, findItem(state, name), noDebug),
		stop: (name) => stopItem(state, findItem(state, name)),
		stopAll: () => vscode.commands.executeCommand('jbServices.stopAll'),
		restart: (name) => restartItem(state, findItem(state, name)),
		createGroup: (name, members, folder) => createGroup(state, folder || vscode.workspace.workspaceFolders[0], name, members),
		deleteGroup: (name) => deleteGroup(state, findItem(state, name)),
		runningNames: () => knownSessionNames(state),
		runningModes: () => Object.fromEntries([...state.running.keys()].map((key) => [state.running.get(key).name, Boolean(state.modes.get(key))])),
		statusBarText: () => state.statusBar.text,
		viewMessage: () => state.view.message
	};
}

function deactivate() {}

module.exports = { activate, deactivate };
