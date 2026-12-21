const path = require('path');
const vscode = require('vscode');
const { discoverPackages, noteSharedLocalUrls, detectPackageManager } = require('./lib/discovery');
const { CONFIG_MARKER, scriptDebugConfig, groupCompound } = require('./lib/configs');
const { readLaunch, prepareLaunchFile, ownershipProblem, writeGroup, removeGroup } = require('./lib/launchFile');
const { createLifecycle } = require('./lib/lifecycle');
const { resolveMember } = require('./lib/members');
const { scriptKey, configKey, serviceKey, portsOfActiveApps, containsAny } = require('./lib/services');
const { VITE_CONFIG_FILES } = require('./lib/viteConfig');

const STORAGE_KEY = 'jbServices.groups';
const STOP_TIMEOUT_MS = 10000;
const PROGRESS_START_MS = 50;
const WATCHED_FILES = ['package.json', 'pnpm-workspace.yaml', 'launch.json', ...VITE_CONFIG_FILES];

function createState(context) {
	const state = {
		context,
		folders: [],
		foldersWarned: new Set(),
		emitter: new vscode.EventEmitter(),
		output: vscode.window.createOutputChannel('Services')
	};
	state.lifecycle = createLifecycle({
		start: ({ folder, config }, noDebug) => vscode.debug.startDebugging(folder, config, { noDebug: Boolean(noDebug) }),
		stop: (session) => stopSession(state, session),
		onChange: () => showChange(state),
		stopTimeoutMs: STOP_TIMEOUT_MS
	});
	return state;
}

function stopSession(state, session) {
	Promise.resolve(vscode.debug.stopDebugging(session)).catch((error) => state.output.appendLine(`Stop of "${session.name}" failed: ${error.message}`));
}

function showChange(state) {
	state.emitter.fire();
	updateStatusBar(state);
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

function warnLaunchError(state, folder) {
	const key = folder.uri.toString();
	if (state.foldersWarned.has(key)) return;
	state.foldersWarned.add(key);
	vscode.window.showWarningMessage(`Services: .vscode/launch.json in ${folder.name} could not be read, so its configurations are not listed.`, 'Show log').then((choice) => {
		if (choice) state.output.show();
	});
}

function loadFolder(state, folder) {
	const root = folder.uri.fsPath;
	const errors = [];
	let packageManager = 'npm';
	let packages = [];
	const packageDirs = [];
	try {
		packageManager = detectPackageManager(root);
		packages = discoverPackages(root, errors, packageDirs);
	} catch (error) {
		errors.push(`Package scripts could not be read: ${error.message}`);
	}
	let launch = { configurations: [], compounds: [] };
	try {
		launch = readLaunch(root);
		state.foldersWarned.delete(folder.uri.toString());
	} catch (error) {
		errors.push(`.vscode/launch.json could not be read: ${error.message}`);
		warnLaunchError(state, folder);
	}
	const launchGroups = launch.compounds
		.filter((compound) => typeof compound.name === 'string')
		.map((compound, index) => ({
			kind: 'group',
			folder,
			name: compound.name,
			members: Array.isArray(compound.configurations) ? compound.configurations : [],
			source: 'launch',
			ownGroup: Boolean(compound[CONFIG_MARKER]),
			id: `launch-group::${index}::${compound.name}`
		}));
	const groups = [
		...launchGroups,
		...storedGroups(state, folder).map((group) => ({ kind: 'group', folder, name: group.name, members: group.members, source: 'storage', ownGroup: true, id: `stored-group::${group.name}` }))
	];
	const named = launch.configurations.filter((config) => typeof config.name === 'string');
	const configs = named
		.filter((config) => !config[CONFIG_MARKER])
		.map((config, index) => ({ kind: 'config', folder, name: config.name, key: configKey(folder, config.name), id: `config::${index}::${config.name}` }));
	return { folder, packages, packageManager, watchedDirs: [...packageDirs, path.join(root, '.vscode')], scripts: [], groups, configs, errors, launchNames: named.map((config) => config.name), ownConfigurations: named.filter((config) => config[CONFIG_MARKER]) };
}

function addScripts(entry) {
	const { folder, packages, packageManager } = entry;
	entry.scripts = packages.flatMap((pkg) =>
		pkg.scripts.map((script) => {
			const config = scriptDebugConfig(pkg, script, packageManager);
			return { kind: 'script', folder, pkg, entry: script, packageManager, name: config.name, config, key: scriptKey(folder, pkg.dir, script.script), id: `script::${pkg.dir}::${script.script}` };
		})
	);
}

function withKey(entries, ref) {
	const { scripts } = entries.find((entry) => entry.folder === ref.folder);
	return { ...ref, key: serviceKey(ref.folder, scripts, ref.name) };
}

function resolveGroupMembers(entries) {
	for (const entry of entries) {
		for (const group of entry.groups) {
			group.members = group.members
				.map((member) => resolveMember(entries, entry, member, group.ownGroup))
				.filter(Boolean)
				.map((ref) => withKey(entries, ref));
		}
	}
}

function logNewErrors(state, entry) {
	const previous = folderEntryOf(state, entry.folder);
	entry.errors
		.filter((message) => !previous || !previous.errors.includes(message))
		.forEach((message) => state.output.appendLine(`${entry.folder.uri.fsPath}: ${message}`));
}

function refresh(state) {
	const entries = (vscode.workspace.workspaceFolders || []).map((folder) => {
		try {
			return loadFolder(state, folder);
		} catch (error) {
			return { folder, packages: [], watchedDirs: [], scripts: [], groups: [], configs: [], errors: [`Could not load this folder: ${error.message}`], launchNames: [], ownConfigurations: [] };
		}
	});
	noteSharedLocalUrls(entries.flatMap((entry) => entry.packages));
	entries.forEach(addScripts);
	resolveGroupMembers(entries);
	entries.forEach((entry) => logNewErrors(state, entry));
	state.folders = entries;
	showChange(state);
}

// Shows the progress bar of the Services view. Reading the folders blocks this process, so VS Code gets a turn first to draw it.
function refreshWithProgress(state) {
	state.loading = vscode.window.withProgress({ location: { viewId: 'jbServices.tree' } }, async () => {
		await new Promise((resolve) => setTimeout(resolve, PROGRESS_START_MS));
		refresh(state);
		state.loaded = true;
	});
	return state.loading;
}

function allItems(state) {
	return state.folders.flatMap((entry) => [...entry.groups, ...entry.scripts, ...entry.configs]);
}

function findItem(state, name) {
	return allItems(state).find((item) => item.name === name);
}

function requireItem(state, name) {
	const item = findItem(state, name);
	if (!item) throw new Error(`Services has no script, configuration or group named "${name}".`);
	return item;
}

function targetsOf(item) {
	return item.kind === 'group' ? item.members : [item];
}

function memberKeys(item) {
	return targetsOf(item).map((ref) => ref.key);
}

function isBusy(state, ref) {
	return state.lifecycle.isBusy(ref.key);
}

function runningCount(state, item) {
	return memberKeys(item).filter(state.lifecycle.isRunning).length;
}

function startingCount(state, item) {
	return memberKeys(item).filter(state.lifecycle.isStarting).length;
}

function isRunning(state, item) {
	return runningCount(state, item) > 0;
}

function folderEntryOf(state, folder) {
	return state.folders.find((entry) => entry.folder.uri.toString() === folder.uri.toString());
}

function allScripts(state) {
	return state.folders.flatMap((entry) => entry.scripts);
}

function scriptConfigOf(state, folder, name) {
	const folderEntry = folderEntryOf(state, folder);
	const script = folderEntry && folderEntry.scripts.find((item) => item.name === name);
	return script ? script.config : undefined;
}

function targetOf(state, ref) {
	const script = allScripts(state).find((item) => item.key === ref.key);
	if (!script) return { folder: ref.folder, config: ref.name };
	const otherPorts = portsOfActiveApps(allScripts(state), (key) => key !== script.key && state.lifecycle.isActive(key));
	return { folder: ref.folder, config: scriptDebugConfig(script.pkg, script.entry, script.packageManager, otherPorts) };
}

function hasLaunchConfig(state, folder, name) {
	const folderEntry = folderEntryOf(state, folder);
	return Boolean(folderEntry) && folderEntry.configs.some((config) => config.name === name);
}

function reportStartFailure(state, item, reason) {
	state.output.appendLine(`Start of "${item.name}" failed: ${reason}`);
	vscode.window.showErrorMessage(`Could not start "${item.name}". ${reason}`, 'Show log').then((choice) => {
		if (choice) state.output.show();
	});
}

function isMissing(state, ref) {
	return !scriptConfigOf(state, ref.folder, ref.name) && !hasLaunchConfig(state, ref.folder, ref.name);
}

async function startItem(state, item, noDebug) {
	const { lifecycle } = state;
	try {
		const missing = item.kind === 'group' && item.ownGroup ? item.members.filter((ref) => isMissing(state, ref)) : [];
		if (missing.length) {
			reportStartFailure(state, item, `These members no longer exist: ${missing.map((ref) => ref.name).join(', ')}.`);
		}
		const present = targetsOf(item).filter((ref) => !missing.includes(ref));
		const resumed = lifecycle.resume(present.map((ref) => ref.key));
		const idle = present.filter((ref) => !isBusy(state, ref));
		if (present.length && !idle.length && !resumed) vscode.window.showInformationMessage(`"${item.name}" is already running or starting.`);
		const isUserCompound = item.kind === 'group' && !item.ownGroup;
		const started = isUserCompound && idle.length === present.length
			? await lifecycle.startTogether(present, { folder: item.folder, config: item.name }, noDebug)
			: await lifecycle.startEach(idle, (ref) => targetOf(state, ref), () => noDebug);
		if (started && missing.length) return false;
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

function stopItem(state, item) {
	return state.lifecycle.stopServices(memberKeys(item));
}

async function restartItem(state, item) {
	const previous = targetsOf(item).filter((ref) => state.lifecycle.isRunning(ref.key));
	if (!previous.length) {
		return startItem(state, item, false);
	}
	try {
		const { stuck, started } = await state.lifecycle.restart(previous, (ref) => targetOf(state, ref));
		if (stuck.length) {
			vscode.window.showWarningMessage(`Not restarted: ${stuck.map((ref) => ref.name).join(', ')} did not stop within ${STOP_TIMEOUT_MS / 1000} seconds.`);
		} else if (!started) {
			reportStartFailure(state, item, 'It stopped, but VS Code did not start it again (a pre-launch task failed or the start was cancelled).');
		}
		return started;
	} catch (error) {
		reportStartFailure(state, item, `It stopped, but starting it again failed: ${error.message}`);
		return false;
	}
}

async function createGroup(state, folder, name, memberNames) {
	let blocker;
	try {
		blocker = prepareLaunchFile(folder.uri.fsPath);
		if (!blocker) {
			const configs = memberNames.map((member) => scriptConfigOf(state, folder, member)).filter(Boolean);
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
	if (startingCount(state, item)) return new vscode.ThemeIcon('loading~spin');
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
	if (node.kind === 'error') {
		const item = new vscode.TreeItem(node.label, vscode.TreeItemCollapsibleState.None);
		item.id = node.id;
		item.iconPath = new vscode.ThemeIcon('error', new vscode.ThemeColor('errorForeground'));
		item.tooltip = `${node.label}\nThe Services log has the details.`;
		item.contextValue = 'error';
		return item;
	}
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
	const starting = startingCount(state, node);
	const total = targetsOf(node).length;
	const status = count === 0 ? (starting ? 'starting' : 'stopped') : count < total ? 'partial' : 'running';
	item.contextValue = `${contextKind(node)}.${status}`;
	if (node.kind === 'group') {
		item.description = `${starting ? 'starting · ' : ''}${count}/${total} running${node.source === 'storage' ? ' · stored in VS Code' : ''}`;
		item.tooltip = node.members.map((ref) => (ref.folder === node.folder ? ref.name : `${ref.name} (${ref.folder.name})`)).join('\n');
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
	(entry.errors || []).forEach((message, index) => nodes.push({ kind: 'error', id: `${base}::error::${index}`, label: message }));
	if (entry.groups.length) nodes.push({ kind: 'section', id: `${base}::groups`, label: 'Groups', items: entry.groups });
	for (const pkg of entry.packages) {
		const items = entry.scripts.filter((script) => script.pkg === pkg);
		if (items.length) nodes.push({ kind: 'package', id: `${base}::pkg::${pkg.dir}`, label: pkg.name, description: pkg.relativeDir, items });
	}
	if (entry.configs.length) nodes.push({ kind: 'section', id: `${base}::launch`, label: 'launch.json', items: entry.configs });
	return nodes;
}

function runningServices(state) {
	return allItems(state).filter((item) => item.kind !== 'group' && state.lifecycle.isRunning(item.key));
}

function updateStatusBar(state) {
	state.statusBarVisible = allItems(state).length > 0;
	if (!state.statusBarVisible) {
		state.statusBar.hide();
		return;
	}
	state.statusBar.show();
	const names = runningServices(state).map((item) => item.name);
	state.statusBar.text = names.length ? `$(debug-alt) ${names.length} running` : '$(debug-alt) Services';
	state.statusBar.tooltip = names.length ? names.join('\n') : 'Pick a service to debug';
}

function updateView(state) {
	if (!state.view) return;
	if (!(vscode.workspace.workspaceFolders || []).length) {
		state.view.message = 'Open a folder to see its services.';
	} else if (!allItems(state).length && !state.folders.some((entry) => entry.errors.length)) {
		state.view.message = 'No package scripts or launch configurations found.';
	} else {
		state.view.message = undefined;
	}
}

function pickerIcon(state, item) {
	if (startingCount(state, item)) return '$(loading~spin)';
	return isRunning(state, item) ? '$(circle-filled)' : '$(circle-outline)';
}

async function pickItem(state, placeHolder, filter, emptyMessage) {
	await state.loading;
	const items = allItems(state).filter(filter || (() => true));
	if (!items.length) {
		vscode.window.showInformationMessage(allItems(state).length ? emptyMessage : 'Services has no scripts or launch configurations here.');
		return undefined;
	}
	const multi = state.folders.length > 1;
	const picked = await vscode.window.showQuickPick(
		items.map((item) => ({
			label: `${pickerIcon(state, item)} ${item.name}`,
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
	await state.loading;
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

function keyOfSession(state, session) {
	const folder = session.workspaceFolder;
	const starting = state.lifecycle.startingRefs().find((ref) => ref.name === session.name && folder && ref.folder.uri.toString() === folder.uri.toString());
	if (starting) return starting.key;
	const folderEntry = folder && folderEntryOf(state, folder);
	return serviceKey(folder, folderEntry ? folderEntry.scripts : [], session.name, session.configuration);
}

// The key of a session needs the scripts of its folder, so an early session waits for the first load.
function onceLoaded(state, action) {
	if (state.loaded) action();
	else state.firstLoad.then(action);
}

function trackSessions(state, context) {
	context.subscriptions.push(
		vscode.debug.onDidStartDebugSession((session) => {
			if (session.parentSession) return;
			onceLoaded(state, () => state.lifecycle.sessionStarted(keyOfSession(state, session), session, Boolean(session.configuration && session.configuration.noDebug)));
		}),
		vscode.debug.onDidTerminateDebugSession((session) => onceLoaded(state, () => state.lifecycle.sessionEnded(session)))
	);
}

function stopAll(state) {
	state.lifecycle.cancel();
	return vscode.debug.stopDebugging();
}

function registerCommands(state, context) {
	function canStart(item) {
		return targetsOf(item).some((ref) => !isBusy(state, ref));
	}
	function canRestart(item) {
		return isRunning(state, item);
	}
	function canStop(item) {
		return targetsOf(item).some((ref) => isBusy(state, ref));
	}
	function isGroup(item) {
		return item.kind === 'group';
	}
	function withItem(handler, placeHolder, filter, emptyMessage) {
		return async (node) => {
			const item = node || (await pickItem(state, placeHolder, filter, emptyMessage));
			if (item) return handler(item);
		};
	}
	const commands = {
		'jbServices.refresh': () => refreshWithProgress(state),
		'jbServices.debug': withItem((item) => startItem(state, item, false), 'Debug a service', canStart, 'Every service is already running or starting.'),
		'jbServices.run': withItem((item) => startItem(state, item, true), 'Run a service without debugging', canStart, 'Every service is already running or starting.'),
		'jbServices.stop': withItem((item) => stopItem(state, item), 'Stop a service', canStop, 'No service is running.'),
		'jbServices.restart': withItem((item) => restartItem(state, item), 'Restart a service', canRestart, 'No service is running.'),
		'jbServices.stopAll': () => stopAll(state),
		'jbServices.newGroup': () => newGroupFlow(state),
		'jbServices.deleteGroup': withItem((item) => isGroup(item) && deleteGroup(state, item), 'Delete a group', isGroup, 'There are no groups.'),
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
	const watcher = vscode.workspace.createFileSystemWatcher(`**/{${WATCHED_FILES.join(',')}}`);
	watcher.onDidChange(schedule);
	watcher.onDidCreate(schedule);
	watcher.onDidDelete(schedule);
	const deletions = vscode.workspace.createFileSystemWatcher('**/*', true, true, false);
	// Deleting a folder is one event for the folder, without events for the files in it.
	deletions.onDidDelete((uri) => {
		if (containsAny(uri.fsPath, state.folders.flatMap((entry) => entry.watchedDirs))) schedule(uri);
	});
	context.subscriptions.push(watcher, deletions, vscode.workspace.onDidChangeWorkspaceFolders(() => schedule()), { dispose: () => clearTimeout(timer) });
}

function activate(context) {
	const state = createState(context);
	state.statusBar = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 100);
	state.statusBar.command = 'jbServices.pick';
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
	state.firstLoad = refreshWithProgress(state);

	return {
		refresh: () => refresh(state),
		items: () => allItems(state).map((item) => ({ kind: item.kind, name: item.name, config: item.config })),
		start: async (name, noDebug) => startItem(state, requireItem(state, name), noDebug),
		stop: async (name) => stopItem(state, requireItem(state, name)),
		stopAll: () => vscode.commands.executeCommand('jbServices.stopAll'),
		restart: async (name) => restartItem(state, requireItem(state, name)),
		createGroup: (name, members) => createGroup(state, vscode.workspace.workspaceFolders[0], name, members),
		deleteGroup: async (name) => deleteGroup(state, requireItem(state, name)),
		runningNames: () => runningServices(state).map((item) => item.name),
		runningModes: () => Object.fromEntries(runningServices(state).map((item) => [item.name, state.lifecycle.noDebugOf(item.key)])),
		sessionId: (name) => {
			const service = runningServices(state).find((item) => item.name === name);
			return service ? state.lifecycle.sessionOf(service.key).id : undefined;
		},
		errors: () => state.folders.flatMap((entry) => entry.errors),
		statusBarText: () => state.statusBar.text,
		statusBarVisible: () => state.statusBarVisible
	};
}

function deactivate() {}

module.exports = { activate, deactivate };
