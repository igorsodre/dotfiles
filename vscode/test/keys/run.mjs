// Sends real key events to a throwaway VS Code window over the Chrome DevTools Protocol.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const env = process.env;
const RESULT_FILE = env.KEYS_RESULT_FILE;
const IS_MAC = env.OS === 'darwin';
const WORK = path.dirname(RESULT_FILE);
const REQUEST_FILE = path.join(WORK, 'keys-request.json');
const STATE_FILE = path.join(WORK, 'keys-state.json');
const results = [];

function record(name, ok, detail) {
	results.push({ name, ok: Boolean(ok), detail: detail === undefined ? undefined : JSON.stringify(detail) });
	fs.writeFileSync(RESULT_FILE, JSON.stringify(results, null, 1));
}

function sleep(ms) {
	return new Promise((resolve) => setTimeout(resolve, ms));
}

function readState() {
	try {
		return JSON.parse(fs.readFileSync(STATE_FILE, 'utf8'));
	} catch {
		return undefined;
	}
}

async function waitState(predicate, timeoutMs = 4000) {
	const end = Date.now() + timeoutMs;
	let state;
	while (Date.now() < end) {
		state = readState();
		if (state && predicate(state)) return state;
		await sleep(100);
	}
	return undefined;
}

let requestId = 0;
async function helper(action, args) {
	requestId += 1;
	fs.writeFileSync(REQUEST_FILE, JSON.stringify({ id: requestId, action, args }));
	const state = await waitState((current) => current.ack >= requestId, 30000);
	if (!state) throw new Error(`helper action ${action} did not finish`);
	return state;
}

const KEY_CODES = { Escape: 27, F6: 117, F12: 123, PageUp: 33, PageDown: 34, ArrowLeft: 37, ArrowRight: 39, ArrowDown: 40, ';': 186 };
const MODIFIER_BITS = { alt: 1, ctrl: 2, meta: 4, shift: 8 };

const physicalCodes = { ';': 'Semicolon' };

async function learnLayout(cdp) {
	const response = await cdp.send('Runtime.evaluate', {
		awaitPromise: true,
		returnByValue: true,
		expression: `navigator.keyboard.getLayoutMap().then((map) => { for (const [code, key] of map) if (key === ';') return code; return null; })`
	});
	const code = response.result && response.result.result && response.result.result.value;
	if (code) physicalCodes[';'] = code;
	return physicalCodes[';'];
}

function describeKey(name) {
	if (KEY_CODES[name] !== undefined) {
		return { key: name, code: physicalCodes[name] || name, windowsVirtualKeyCode: KEY_CODES[name] };
	}
	if (/^\d$/.test(name)) return { key: name, code: `Digit${name}`, windowsVirtualKeyCode: name.charCodeAt(0) };
	return { key: name, code: `Key${name.toUpperCase()}`, windowsVirtualKeyCode: name.toUpperCase().charCodeAt(0) };
}

function connect(webSocketUrl) {
	const socket = new WebSocket(webSocketUrl);
	let id = 0;
	const pending = new Map();
	socket.addEventListener('message', (event) => {
		const message = JSON.parse(event.data);
		if (pending.has(message.id)) {
			pending.get(message.id)(message);
			pending.delete(message.id);
		}
	});
	return new Promise((resolve) => {
		socket.addEventListener('open', () =>
			resolve({
				send(method, params = {}) {
					id += 1;
					socket.send(JSON.stringify({ id, method, params }));
					return new Promise((done) => pending.set(id, done));
				},
				close: () => socket.close()
			})
		);
	});
}

async function press(cdp, spec) {
	const parts = spec.split('+');
	const name = parts.pop();
	const modifiers = parts.reduce((bits, part) => bits | MODIFIER_BITS[part], 0);
	const key = describeKey(name);
	const printable = modifiers === 0 && name.length === 1;
	await cdp.send('Input.dispatchKeyEvent', { type: printable ? 'keyDown' : 'rawKeyDown', modifiers, ...key, ...(printable ? { text: name } : {}) });
	await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', modifiers, ...key });
	await sleep(250);
}

// Dead-key input reaches the editor as a composition.
async function typeDeadKey(cdp, char) {
	await cdp.send('Input.imeSetComposition', { text: char, selectionStart: 1, selectionEnd: 1 });
	await cdp.send('Input.insertText', { text: char });
	await sleep(250);
}

async function typeText(cdp, text) {
	for (const char of text) await press(cdp, char);
}

const MOD = IS_MAC ? 'meta' : 'ctrl';

async function runChecks(cdp) {
	let state = await helper('resetSample', { line: 0 });
	const firstLine = state.sampleLines[0];
	const lineCount = state.sampleLines.length;
	await press(cdp, `${MOD}+shift+d`);
	state = await waitState((current) => current.sampleLines && current.sampleLines.length === lineCount + 1);
	record(`${MOD}+shift+d duplicates the line`, state && state.sampleLines[1] === firstLine, state && state.sampleLines.slice(0, 2));

	state = await helper('resetSample', { line: 0 });
	await press(cdp, `${MOD}+j`);
	state = await waitState((current) => current.sampleLines && current.sampleLines.length === lineCount - 1);
	record(`${MOD}+j joins lines`, Boolean(state), state && state.sampleLines[0]);

	await helper('resetSample', { line: 0 });
	const addCursorKey = IS_MAC ? 'meta+shift+ArrowDown' : 'ctrl+shift+ArrowDown';
	await press(cdp, addCursorKey);
	state = await waitState((current) => current.cursors === 2);
	record(`${addCursorKey} adds a cursor below`, Boolean(state), readState().cursors);

	await helper('openApiThenSample');
	await press(cdp, 'shift+F12');
	state = await waitState((current) => current.activeFile === 'main.js');
	record('shift+F12 navigates back', Boolean(state), readState().activeFile);

	await helper('openApiThenSample');
	const [previousTabKey, nextTabKey] = IS_MAC ? ['meta+alt+ArrowLeft', 'meta+alt+ArrowRight'] : ['ctrl+PageUp', 'ctrl+PageDown'];
	await press(cdp, previousTabKey);
	state = await waitState((current) => current.activeFile === 'main.js');
	record(`${previousTabKey} switches to the previous tab`, Boolean(state), readState().activeFile);
	await press(cdp, nextTabKey);
	state = await waitState((current) => current.activeFile === 'sample.ts');
	record(`${nextTabKey} switches to the next tab`, Boolean(state), readState().activeFile);

	await helper('showExplorerAndPanel');
	const visibleBefore = await partsVisible(cdp);
	await press(cdp, `${MOD}+;`);
	await press(cdp, `${MOD}+h`);
	await sleep(500);
	const visibleAfter = await partsVisible(cdp);
	record(`${MOD}+; ${MOD}+h hides the side bar and the panel`, visibleBefore.sidebar && visibleBefore.panel && !visibleAfter.sidebar && !visibleAfter.panel, { visibleBefore, visibleAfter });

	await helper('showServices');
	await evaluate(cdp, `(() => {
		const bar = [...document.querySelectorAll('.part.panel .monaco-progress-container')];
		window.barTime = 0;
		let since;
		new MutationObserver(() => {
			const active = bar.some((element) => element.classList.contains('active'));
			if (active && since === undefined) since = performance.now();
			if (!active && since !== undefined) {
				window.barTime = Math.max(window.barTime, performance.now() - since);
				since = undefined;
			}
		}).observe(document.querySelector('.part.panel'), { subtree: true, attributes: true, attributeFilter: ['class'] });
	})()`);
	await helper('refreshServices');
	await sleep(1000);
	const barTime = await evaluate(cdp, 'window.barTime');
	// VS Code shows the bar for a few milliseconds of its own when the list is redrawn.
	record('the Services view shows its progress bar while it reads the folders', barTime >= 40, barTime);

	const REPLACE_KEY = IS_MAC ? 'meta+alt+f' : 'ctrl+h';
	for (const mode of ['normal', 'insert', 'visual']) {
		for (const [key, part] of [[`${MOD}+f`, 'find'], [REPLACE_KEY, 'replace'], [`${MOD}+shift+f`, 'findInFiles'], [`${MOD}+shift+h`, 'replaceInFiles']]) {
			await helper('resetSample', { line: 1 });
			await helper('closeSearch');
			if (mode !== 'normal') await press(cdp, mode === 'insert' ? 'i' : 'v');
			const inMode = Boolean(await waitState((current) => current.mode === mode));
			const before = await searchShown(cdp);
			await press(cdp, key);
			await sleep(500);
			const after = await searchShown(cdp);
			record(`${key} opens ${part} in ${mode} mode`, inMode && before !== part && after === part, { inMode, before, after });
		}
	}
	await helper('closeSearch');

	await helper('startDebugPaused');
	const pausedState = readState();
	await press(cdp, 'F6');
	state = await waitState((current) => current.debug.continued > pausedState.debug.continued, 5000);
	record('F6 continues a paused debug session', pausedState.debug.stopped > 0 && Boolean(state), readState().debug);
	await helper('stopDebug');

	const sample = (await helper('resetSample', { line: 0 })).sampleLines;
	const totalLine = sample.findIndex((line) => line.includes('const total'));
	await helper('resetSample', { line: totalLine, character: sample[totalLine].indexOf('total') });
	await press(cdp, 'i');
	await press(cdp, `ctrl+w`);
	await typeText(cdp, 'X');
	state = await waitState((current) => current.sampleLines && current.sampleLines[totalLine].includes('totalX'));
	record('insert-mode Ctrl+W moves to the end of the word', Boolean(state), readState().sampleLines[totalLine]);
	record('insert-mode Ctrl+W keeps the editor open', readState().tabs.includes('sample.ts'), readState().tabs);
	await press(cdp, 'Escape');

	await helper('resetSample', { line: totalLine, character: sample[totalLine].indexOf('total') });
	await press(cdp, 'i');
	const capsLockCode = IS_MAC ? 'Escape' : 'CapsLock';
	await cdp.send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'Escape', code: capsLockCode, windowsVirtualKeyCode: 27 });
	await cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Escape', code: capsLockCode, windowsVirtualKeyCode: 27 });
	await sleep(250);
	await typeText(cdp, 'x');
	state = await waitState((current) => current.sampleLines && current.sampleLines[totalLine].includes('consttotal'), 5000);
	record('Caps Lock remapped to Escape by the OS leaves insert mode', Boolean(state), readState().sampleLines[totalLine]);

	const templateLine = sample.findIndex((line) => line.includes('const message'));
	for (const operator of ['di', 'vi']) {
		await helper('resetSample', { line: templateLine, character: sample[templateLine].indexOf('prefix') });
		await typeText(cdp, operator);
		await typeDeadKey(cdp, '`');
		if (operator === 'vi') await typeText(cdp, 'd');
		state = await waitState((current) => current.sampleLines && current.sampleLines[templateLine].endsWith('= ``;'));
		record(`${operator}\` works when the backtick is a dead key (composition emulated)`, Boolean(state), readState().sampleLines[templateLine]);
	}

	const addLine = sample.findIndex((line) => line.includes('function add'));
	await helper('resetSample', { line: addLine - 1 });
	await typeText(cdp, 'dafjx');
	state = await waitState((current) => current.sampleLines && current.sampleLines[addLine].startsWith('xport function add'));
	record('daf outside a function deletes nothing and leaves no operator waiting', Boolean(state), readState().sampleLines.slice(addLine - 1, addLine + 1));

	const queryLine = sample.findIndex((line) => line.includes('const query'));
	await helper('resetSample', { line: queryLine + 1, character: 1 });
	await typeText(cdp, 'di');
	await typeDeadKey(cdp, '`');
	state = await waitState((current) => current.sampleLines && current.sampleLines[queryLine].endsWith('query = ``;'));
	record('di` with a dead key empties a literal that spans lines (composition emulated)', Boolean(state), readState().sampleLines.slice(queryLine));

	const lineOf = (text) => sample.findIndex((line) => line.includes(text));
	const functionLines = ['constructor(', 'greet(', 'function add', 'const multiply'].map(lineOf);
	await helper('resetSample', { line: 0 });
	const visited = [];
	for (const key of ['2', '2', '2', '2', '1', '1', '1']) {
		const before = readState().selection;
		await press(cdp, `${MOD}+${key}`);
		await waitState((current) => current.selection && current.selection[0] !== before[0]);
		visited.push(readState().selection[0]);
	}
	const [first, second, third, fourth] = functionLines;
	record(`${MOD}+2 and ${MOD}+1 go to the next and previous function`, visited.join() === [first, second, third, fourth, third, second, first].join(), { visited, functionLines });

	await helper('resetSample', { line: 0 });
	await press(cdp, 'i');
	await press(cdp, `${MOD}+2`);
	await waitState((current) => current.selection && current.selection[0] === first);
	await typeText(cdp, 'x');
	state = await waitState((current) => current.sampleLines && current.sampleLines[first].includes('xconstructor('));
	record(`insert-mode ${MOD}+2 goes to the next function and stays in insert mode`, Boolean(state), { selection: readState().selection, line: readState().sampleLines[first] });
	await press(cdp, 'Escape');

	await helper('resetSample', { line: 0 });
	await press(cdp, IS_MAC ? 'meta+w' : 'ctrl+w');
	state = await waitState((current) => !current.tabs.includes('sample.ts'));
	record(`normal-mode ${MOD}+w closes the editor tab`, Boolean(state), readState().tabs);

	await helper('resetSample', { line: 0 });
	await typeText(cdp, 'ma');
	await helper('resetSample', { line: 15 });
	await cdp.send('Input.imeSetComposition', { text: '`', selectionStart: 1, selectionEnd: 1 });
	await cdp.send('Input.insertText', { text: 'à' });
	state = await waitState((current) => current.selection && current.selection[0] === 0);
	record('a dead-key composed à jumps to mark a (composition emulated)', Boolean(state), readState().selection);
}

async function evaluate(cdp, expression) {
	const response = await cdp.send('Runtime.evaluate', { returnByValue: true, expression });
	return response.result.result.value;
}

// Which search box has the focus.
function searchShown(cdp) {
	return evaluate(cdp, `(() => {
		const shown = (selector) => [...document.querySelectorAll(selector)].some((el) => el.offsetWidth > 0 && el.offsetHeight > 0);
		const focus = document.activeElement;
		if (focus?.closest('.find-widget.visible')) return shown('.find-widget.replaceToggled .replace-part') ? 'replace' : 'find';
		if (focus?.closest('.search-view')) return shown('.search-view .replace-container') ? 'replaceInFiles' : 'findInFiles';
		return 'none';
	})()`);
}

async function partsVisible(cdp) {
	const response = await cdp.send('Runtime.evaluate', {
		returnByValue: true,
		expression: `(() => {
			const shown = (selector) => [...document.querySelectorAll(selector)].some((el) => el.offsetWidth > 0 && el.offsetHeight > 0);
			return { sidebar: shown('.part.sidebar'), panel: shown('.part.panel.bottom, .part.panel.top, .part.panel.left, .part.panel.right'), auxiliarybar: shown('.part.auxiliarybar'), panelClasses: [...document.querySelectorAll('.part.panel')].map((el) => el.className + ':' + el.offsetWidth + 'x' + el.offsetHeight) };
		})()`
	});
	return response.result.result.value;
}

async function main() {
	const userDir = env.USER_DIR;
	const code = spawn(
		env.CODE_EXE,
		[
			`--user-data-dir=${userDir}`,
			`--extensions-dir=${env.EXTENSIONS_DIR}`,
			'--remote-debugging-port=0',
			'--disable-gpu',
			'--skip-welcome',
			'--skip-release-notes',
			'--disable-workspace-trust',
			'--new-window',
			`--extensionDevelopmentPath=${path.join(env.TEST_DIR, 'keys', 'helper')}`,
			env.FIXTURE
		],
		{
			env: { ...env, PATH: `${path.join(env.TEST_DIR, 'bin')}:${env.PATH}`, KEYS_REQUEST_FILE: REQUEST_FILE, KEYS_STATE_FILE: STATE_FILE },
			stdio: 'ignore'
		}
	);
	try {
		const portFile = path.join(userDir, 'DevToolsActivePort');
		const end = Date.now() + 60000;
		while (!fs.existsSync(portFile) && Date.now() < end) await sleep(200);
		const port = fs.readFileSync(portFile, 'utf8').split('\n')[0];
		let page;
		while (!page && Date.now() < end) {
			const targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json().catch(() => []);
			page = targets.find((target) => target.type === 'page' && /workbench/.test(target.url));
			if (!page) await sleep(500);
		}
		const cdp = await connect(page.webSocketDebuggerUrl);
		await cdp.send('Emulation.setFocusEmulationEnabled', { enabled: true });
		await cdp.send('Page.bringToFront');
		if (!(await waitState(() => true, 60000))) throw new Error('the helper extension never started');
		record('the keyboard layout reports which key types ;', Boolean(await learnLayout(cdp)), physicalCodes[';']);
		await runChecks(cdp);
		cdp.close();
		record('suite finished without an exception', true);
	} catch (error) {
		record('suite finished without an exception', false, error.stack);
	} finally {
		code.kill();
	}
}

await main();
