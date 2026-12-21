const test = require('node:test');
const assert = require('node:assert/strict');
const Module = require('module');
const path = require('path');

const FIXTURE = path.join(__dirname, '..', 'fixtures', 'monorepo');
const EXTENSION = path.join(__dirname, '..', '..', 'extension', 'jb-services', 'extension.js');

function disposable() {
	return { dispose() {} };
}

class EventEmitter {
	constructor() {
		this.listeners = [];
		this.event = (listener) => {
			this.listeners.push(listener);
			return disposable();
		};
	}
	fire(value) {
		this.listeners.forEach((listener) => listener(value));
	}
	dispose() {}
}

function fakeVscode(folder) {
	const started = new EventEmitter();
	const ended = new EventEmitter();
	const progress = [];
	const registered = {};
	const watcher = { onDidChange: disposable, onDidCreate: disposable, onDidDelete: disposable, dispose() {} };
	return {
		started,
		ended,
		progress,
		EventEmitter,
		StatusBarAlignment: { Left: 1 },
		registered,
		commands: {
			registerCommand(id, handler) {
				registered[id] = handler;
				return disposable();
			}
		},
		debug: { onDidStartDebugSession: started.event, onDidTerminateDebugSession: ended.event },
		window: {
			createOutputChannel: () => ({ appendLine() {}, dispose() {} }),
			createStatusBarItem: () => ({ show() {}, hide() {}, dispose() {} }),
			createTreeView: () => ({ dispose() {} }),
			withProgress(options, task) {
				progress.push(options.location.viewId);
				return task();
			}
		},
		workspace: { workspaceFolders: [folder], createFileSystemWatcher: () => watcher, onDidChangeWorkspaceFolders: disposable }
	};
}

function activateWith(vscode) {
	const load = Module._load;
	Module._load = (request, ...rest) => (request === 'vscode' ? vscode : load(request, ...rest));
	try {
		delete require.cache[EXTENSION];
		return require(EXTENSION).activate({ subscriptions: [], workspaceState: { get: (key, fallback) => fallback, update: async () => {} } });
	} finally {
		Module._load = load;
	}
}

async function untilLoaded(api) {
	while (!api.items().length) await new Promise((resolve) => setTimeout(resolve, 10));
}

const FOLDER = { name: 'monorepo', uri: { fsPath: FIXTURE, toString: () => `file://${FIXTURE}` } };
const SESSION = { id: '1', name: 'worker › start', workspaceFolder: FOLDER, configuration: { name: 'worker › start' } };

test('the first load shows progress in the Services view, and a session that starts before it ends is shown on its script', async () => {
	const vscode = fakeVscode(FOLDER);
	const api = activateWith(vscode);
	vscode.started.fire(SESSION);
	await untilLoaded(api);
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(vscode.progress, ['jbServices.tree']);
	assert.deepEqual(api.runningNames(), ['worker › start']);
	vscode.ended.fire(SESSION);
	assert.deepEqual(api.runningNames(), []);
});

test('a session that ends while Refresh runs during the first load is not left as running', async () => {
	const vscode = fakeVscode(FOLDER);
	const api = activateWith(vscode);
	await new Promise((resolve) => setTimeout(resolve, 20));
	const refreshed = vscode.registered['jbServices.refresh']();
	vscode.started.fire(SESSION);
	await untilLoaded(api);
	vscode.ended.fire(SESSION);
	await refreshed;
	await new Promise((resolve) => setImmediate(resolve));
	assert.deepEqual(api.runningNames(), []);
});
