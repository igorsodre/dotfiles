// Test-only helper: runs setup actions that run.mjs requests and writes editor state to a file.
const vscode = require('vscode');
const fs = require('fs');
const path = require('path');

const REQUEST_FILE = process.env.KEYS_REQUEST_FILE;
const STATE_FILE = process.env.KEYS_STATE_FILE;

const debugEvents = { stopped: 0, continued: 0 };
let lastAck = 0;

function sleep(ms) {
	return new Promise((resolve) => setTimeout(resolve, ms));
}

function fixturePath(...parts) {
	return path.join(vscode.workspace.workspaceFolders[0].uri.fsPath, ...parts);
}

function SAMPLE() {
	return fixturePath('packages', 'shared', 'src', 'sample.ts');
}

function API_MAIN() {
	return fixturePath('apps', 'api', 'src', 'main.js');
}

async function openFile(file) {
	const doc = await vscode.workspace.openTextDocument(vscode.Uri.file(file));
	return vscode.window.showTextDocument(doc, { preview: false });
}

async function revertDirtyDocuments() {
	for (const doc of vscode.workspace.textDocuments.filter((candidate) => candidate.isDirty && candidate.uri.scheme === 'file')) {
		await vscode.window.showTextDocument(doc, { preview: false });
		await vscode.commands.executeCommand('workbench.action.files.revert');
	}
}

async function resetSample(args) {
	await vscode.commands.executeCommand('vscode-neovim.escape');
	await revertDirtyDocuments();
	await vscode.commands.executeCommand('workbench.action.closeAllEditors');
	const editor = await openFile(SAMPLE());
	await vscode.commands.executeCommand('vscode-neovim.escape');
	const position = new vscode.Position(args.line || 0, args.character || 0);
	editor.selection = new vscode.Selection(position, position);
	await sleep(400);
}

const ACTIONS = {
	resetSample,
	async openApiThenSample() {
		await revertDirtyDocuments();
		await vscode.commands.executeCommand('workbench.action.closeAllEditors');
		await openFile(API_MAIN());
		await sleep(300);
		await openFile(SAMPLE());
		await sleep(300);
	},
	async showExplorerAndPanel() {
		await vscode.commands.executeCommand('workbench.view.explorer');
		await vscode.commands.executeCommand('workbench.action.focusPanel');
		await vscode.commands.executeCommand('workbench.action.focusActiveEditorGroup');
	},
	async showServices() {
		await vscode.commands.executeCommand('jbServices.tree.focus');
		await sleep(500);
	},
	async refreshServices() {
		await vscode.commands.executeCommand('jbServices.refresh');
	},
	async closeSearch() {
		await vscode.commands.executeCommand('closeFindWidget');
		await vscode.commands.executeCommand('workbench.action.closeSidebar');
		await vscode.commands.executeCommand('workbench.action.focusActiveEditorGroup');
		await sleep(300);
	},
	async startDebugPaused() {
		await openFile(API_MAIN());
		vscode.debug.addBreakpoints([new vscode.SourceBreakpoint(new vscode.Location(vscode.Uri.file(API_MAIN()), new vscode.Position(5, 0)))]);
		await vscode.debug.startDebugging(vscode.workspace.workspaceFolders[0], { type: 'node', request: 'launch', name: 'keys-test', program: API_MAIN() });
		const end = Date.now() + 20000;
		while (debugEvents.stopped === 0 && Date.now() < end) await sleep(200);
		vscode.debug.removeBreakpoints(vscode.debug.breakpoints);
		await vscode.commands.executeCommand('workbench.action.focusActiveEditorGroup');
	},
	async stopDebug() {
		await vscode.debug.stopDebugging();
	}
};

function snapshot() {
	const editor = vscode.window.activeTextEditor;
	const sample = vscode.workspace.textDocuments.find((doc) => doc.uri.fsPath === SAMPLE());
	return {
		ack: lastAck,
		activeFile: editor ? path.basename(editor.document.uri.fsPath) : null,
		selection: editor ? [editor.selection.active.line, editor.selection.active.character] : null,
		mode: !editor ? null : !editor.selection.isEmpty ? 'visual' : editor.options.cursorStyle === vscode.TextEditorCursorStyle.Line ? 'insert' : 'normal',
		cursors: editor ? editor.selections.length : 0,
		sampleLines: sample ? sample.getText().split('\n') : null,
		tabs: vscode.window.tabGroups.all.flatMap((group) => group.tabs.map((tab) => tab.label)),
		debug: { ...debugEvents, sessions: vscode.debug.activeDebugSession ? 1 : 0 }
	};
}

async function pollRequests() {
	let request;
	try {
		request = JSON.parse(fs.readFileSync(REQUEST_FILE, 'utf8'));
	} catch {
		request = undefined;
	}
	if (request && request.id > lastAck) {
		try {
			await ACTIONS[request.action](request.args || {});
		} catch (error) {
			fs.appendFileSync(STATE_FILE + '.errors', `${request.action}: ${error.stack}\n`);
		}
		lastAck = request.id;
	}
	fs.writeFileSync(STATE_FILE, JSON.stringify(snapshot()));
	setTimeout(pollRequests, 150);
}

exports.activate = function activate(context) {
	context.subscriptions.push(
		vscode.debug.registerDebugAdapterTrackerFactory('*', {
			createDebugAdapterTracker() {
				return {
					onDidSendMessage(message) {
						if (message.type === 'event' && message.event === 'stopped') debugEvents.stopped += 1;
						if (message.type === 'event' && message.event === 'continued') debugEvents.continued += 1;
					},
					onWillReceiveMessage(message) {
						if (message.type === 'request' && message.command === 'continue') debugEvents.continued += 1;
					}
				};
			}
		})
	);
	setTimeout(async () => {
		await vscode.extensions.getExtension('asvetliakov.vscode-neovim').activate();
		await sleep(3000);
		pollRequests();
	}, 1000);
};
