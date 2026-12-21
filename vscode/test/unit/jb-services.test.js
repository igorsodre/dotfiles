const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const childProcess = require('child_process');

const LIB = path.join(__dirname, '..', '..', 'extension', 'jb-services', 'lib');
const { discoverPackages, noteSharedLocalUrls, detectPackageManager, readPnpmWorkspacePatterns } = require(path.join(LIB, 'discovery'));
const { scriptDebugConfig, isViteDevScript, groupCompound } = require(path.join(LIB, 'configs'));
const { writeGroup, removeGroup, prepareLaunchFile, ownershipProblem, readLaunch, stripCommentsAndTrailingCommas } = require(path.join(LIB, 'launchFile'));
const { createLifecycle } = require(path.join(LIB, 'lifecycle'));
const { resolveMember } = require(path.join(LIB, 'members'));
const { scriptKey, configKey, serviceKey, portsOfActiveApps, containsAny } = require(path.join(LIB, 'services'));

const FIXTURE = path.join(__dirname, '..', 'fixtures', 'monorepo');
const GIT_ISOLATION = ['-c', 'commit.gpgsign=false', '-c', 'core.hooksPath=/dev/null', '-c', 'user.email=t@t', '-c', 'user.name=t'];
const tempDirs = [];

test.after(() => tempDirs.forEach((dir) => fs.rmSync(dir, { recursive: true, force: true })));

function tempDir() {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'jb-services-'));
	tempDirs.push(dir);
	return dir;
}

function gitRepoFrom(source, files = {}) {
	const dir = tempDir();
	if (source) fs.cpSync(source, dir, { recursive: true });
	for (const [file, text] of Object.entries(files)) {
		fs.mkdirSync(path.dirname(path.join(dir, file)), { recursive: true });
		fs.writeFileSync(path.join(dir, file), text);
	}
	childProcess.execFileSync('git', ['init', '-q', dir]);
	childProcess.execFileSync('git', ['-C', dir, 'add', '.']);
	childProcess.execFileSync('git', ['-C', dir, ...GIT_ISOLATION, 'commit', '-qm', 'fixture']);
	return dir;
}

function gitStatus(dir) {
	return childProcess.execFileSync('git', ['-C', dir, 'status', '--porcelain'], { encoding: 'utf8' });
}

function workspace(yaml, dirs) {
	const root = tempDir();
	fs.writeFileSync(path.join(root, 'package.json'), '{"name":"root"}');
	fs.writeFileSync(path.join(root, 'pnpm-workspace.yaml'), yaml);
	for (const dir of dirs) {
		fs.mkdirSync(path.join(root, dir), { recursive: true });
		fs.writeFileSync(path.join(root, dir, 'package.json'), JSON.stringify({ name: path.basename(dir), scripts: { dev: 'x' } }));
	}
	return root;
}

function discoveredDirs(root) {
	return discoverPackages(root).map((pkg) => pkg.relativeDir);
}

function write(root, file, content) {
	fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true });
	fs.writeFileSync(path.join(root, file), typeof content === 'string' ? content : JSON.stringify(content));
}

// Each app is { dev, config, file, dependencies, scripts }.
function viteRoot(apps) {
	const root = workspace('packages:\n  - apps/*\n', []);
	for (const [name, app] of Object.entries(apps)) {
		write(root, `apps/${name}/package.json`, { name, devDependencies: app.dependencies || { vite: '7' }, scripts: { dev: app.dev || 'vite', ...app.scripts } });
		if (app.config) write(root, `apps/${name}/${app.file || 'vite.config.ts'}`, app.config);
	}
	return root;
}

function scriptItems(folder, packages) {
	return packages.flatMap((pkg) => pkg.scripts.map((entry) => ({ pkg, entry, name: `${pkg.name} › ${entry.script}`, key: scriptKey(folder, pkg.dir, entry.script) })));
}

// Returns for each app whether its dev script opens Chrome on a port, given the apps that run when it starts.
function triggersOf(packages) {
	const items = scriptItems(folderAt('/w'), packages);
	const triggers = {};
	for (const item of items.filter((found) => found.pkg.isViteApp && found.entry.script === 'dev')) {
		triggers[item.pkg.name] = (port, running = []) => {
			const active = items.filter((other) => running.includes(other.pkg.name)).map((other) => other.key);
			const ports = portsOfActiveApps(items, (key) => active.includes(key));
			const { pattern } = scriptDebugConfig(item.pkg, item.entry, 'pnpm', ports).serverReadyAction;
			return new RegExp(pattern).test(`  ➜  Local:   http://localhost:${port}/`);
		};
	}
	return triggers;
}

function viteTriggers(apps) {
	return triggersOf(discoverPackages(viteRoot(apps)));
}

function folderAt(root, name = 'w') {
	return { name, uri: { toString: () => `file://${root}` } };
}

function folderEntry(root, name) {
	const scripts = discoverPackages(root).flatMap((pkg) => pkg.scripts.map((entry) => ({ pkg, entry, name: scriptDebugConfig(pkg, entry, 'pnpm').name })));
	const named = readLaunch(root).configurations;
	return { folder: { name }, scripts, configs: named.filter((config) => !config.jbServices), launchNames: named.map((config) => config.name), ownConfigurations: named.filter((config) => config.jbServices) };
}

function apiGroup(repo) {
	const api = discoverPackages(repo).find((pkg) => pkg.name === 'api');
	const config = scriptDebugConfig(api, api.scripts[0], 'pnpm');
	return { config, compound: groupCompound('backend', [config.name]) };
}

test('reads pnpm workspace patterns with quotes and comments', () => {
	assert.deepEqual(readPnpmWorkspacePatterns(FIXTURE), ['apps/*', 'packages/*']);
});

test('reads pnpm workspace lists without indent, in flow style, and across a comment line', () => {
	const dirs = ['apps/a', 'libs/b'];
	const expected = ['.', 'apps/a', 'libs/b'];
	assert.deepEqual(discoveredDirs(workspace("packages:\n- 'apps/*'\n- libs/*\n", dirs)), expected);
	assert.deepEqual(discoveredDirs(workspace("packages: ['apps/*', \"libs/*\"]\n", dirs)), expected);
	assert.deepEqual(discoveredDirs(workspace('packages:\n  - apps/*\n# libs\n  - libs/*\n', dirs)), expected);
});

test('reads a pnpm flow list that spans several lines', () => {
	const dirs = ['apps/a', 'libs/b', 'tools/c'];
	const yaml = "packages: [\n  'apps/*',\n  # libs too\n  \"libs/*\"\n]\ncatalog:\n  - tools/*\n";
	assert.deepEqual(discoveredDirs(workspace(yaml, dirs)), ['.', 'apps/a', 'libs/b']);
});

test('a pnpm list keeps commas, brackets and # that are inside quotes, and may start on the next line', () => {
	const dirs = ['apps/a', 'libs/b', 'deep/c'];
	const cases = [
		["packages: ['{apps,libs}/*']\n", ['.', 'apps/a', 'libs/b']],
		["packages: [\n  'apps/[a]',\n  'libs/*'\n]\n", ['.', 'apps/a', 'libs/b']],
		["packages:\n  [\n    'apps/*', # one\n    deep/*,\n  ]\n", ['.', 'apps/a', 'deep/c']],
		["packages: # list\n  - 'apps/*' # one\n  - \"deep/*\"\n", ['.', 'apps/a', 'deep/c']]
	];
	for (const [yaml, expected] of cases) assert.deepEqual(discoveredDirs(workspace(yaml, dirs)), expected, yaml);
	assert.deepEqual(readPnpmWorkspacePatterns(workspace("packages: ['a #b', 'it''s']\n", [])), ['a #b', "it's"]);
});

test('a brace pattern that stands for too many patterns is cut off with an error', () => {
	const root = workspace(`packages:\n  - 'x/${'{a,b}'.repeat(24)}'\n  - apps/*\n`, ['apps/a']);
	const errors = [];
	assert.deepEqual(discoverPackages(root, errors).map((pkg) => pkg.relativeDir), ['.', 'apps/a']);
	assert.equal(errors.length, 1);
	assert.match(errors[0], /more than 1000/);
});

test('a broken package.json is reported with its path and the other packages stay listed', () => {
	const root = workspace('packages:\n  - apps/*\n', ['apps/a']);
	write(root, 'apps/web/package.json', '{"name":"web",}');
	write(root, 'apps/list/package.json', '[]');
	write(root, 'apps/bom/package.json', '\uFEFF{"name":"bom","scripts":{"dev":"x"}}');
	let errors = [];
	assert.deepEqual(discoverPackages(root, errors).map((pkg) => pkg.name), ['root', 'a', 'bom']);
	assert.deepEqual(errors.map((message) => message.split(' ')[0]), ['apps/list/package.json', 'apps/web/package.json']);
	write(root, 'package.json', '{');
	errors = [];
	assert.deepEqual(discoverPackages(root, errors).map((pkg) => pkg.name), ['a', 'bom']);
	assert.ok(errors.some((message) => message.startsWith('package.json could not be read')));
});

test('a saved group follows its package when the old name moves to another package', () => {
	const root = workspace('packages:\n  - p/*\n', []);
	write(root, 'p/one/package.json', { name: 'app', scripts: { dev: 'x' } });
	const [, one] = discoverPackages(root);
	const saved = scriptDebugConfig(one, one.scripts[0], 'pnpm');
	fs.mkdirSync(path.join(root, '.vscode'));
	writeGroup(root, groupCompound('g', [saved.name]), [saved]);
	write(root, 'p/one/package.json', { name: 'core', scripts: { dev: 'x' } });
	write(root, 'p/two/package.json', { name: 'app', scripts: { dev: 'x' } });
	const entry = folderEntry(root, 'w');
	assert.equal(resolveMember([entry], entry, 'app › dev', true).name, 'core › dev');
});

test('a saved group finds its script again after another package takes the same name', () => {
	const root = workspace('packages:\n  - p/*\n', []);
	write(root, 'p/one/package.json', { name: 'app', scripts: { dev: 'x', 'test e2e': 'x' } });
	const [, one] = discoverPackages(root);
	const saved = one.scripts.map((entry) => scriptDebugConfig(one, entry, 'pnpm'));
	fs.mkdirSync(path.join(root, '.vscode'));
	writeGroup(root, groupCompound('g', saved.map((config) => config.name)), saved);
	write(root, 'p/first/package.json', { name: 'app', scripts: { dev: 'x', 'test e2e': 'x' } });
	const entry = folderEntry(root, 'w');
	assert.equal(resolveMember([entry], entry, 'app › dev', true).name, 'app (p/one) › dev');
	assert.equal(resolveMember([entry], entry, 'app › test e2e', true).name, 'app (p/one) › test e2e');
});

test('a group without saved configurations uses the plain name only when one package matches', () => {
	const root = workspace('packages:\n  - p/*\n', []);
	write(root, 'p/one/package.json', { name: 'app', scripts: { dev: 'x', only: 'x' } });
	write(root, 'p/two/package.json', { name: 'app', scripts: { dev: 'x' } });
	const entry = folderEntry(root, 'w');
	assert.equal(resolveMember([entry], entry, 'app › only', true).name, 'app (p/one) › only');
	assert.equal(resolveMember([entry], entry, 'app › dev', true).name, 'app › dev');
	fs.rmSync(path.join(root, 'p/two'), { recursive: true });
	const later = folderEntry(root, 'w');
	assert.equal(resolveMember([later], later, 'app (p/one) › dev', true).name, 'app › dev');
});

test('a compound member without a folder is looked up in its own folder, then in the only other folder that has it', () => {
	function entryWith(name, configurations) {
		const root = tempDir();
		write(root, '.vscode/launch.json', { configurations: configurations.map((config) => ({ name: config })) });
		return folderEntry(root, name);
	}
	const a = entryWith('A', ['own']);
	const b = entryWith('B', ['own', 'srv', 'both']);
	const c = entryWith('C', ['both']);
	const entries = [a, b, c];
	function folderNameOf(member) {
		return resolveMember(entries, a, member, false).folder.name;
	}
	assert.equal(folderNameOf('own'), 'A');
	assert.equal(folderNameOf('srv'), 'B');
	assert.equal(folderNameOf('both'), 'A');
	assert.equal(folderNameOf({ name: 'both', folder: 'C' }), 'C');
	assert.equal(resolveMember(entries, a, { folder: 'C' }, false), undefined);
});

test('expands globs inside a path segment, brace lists and exclusions', () => {
	const dirs = ['apps/a-svc', 'apps/web', 'libs/b'];
	assert.deepEqual(discoveredDirs(workspace('packages:\n  - apps/*-svc\n', dirs)), ['.', 'apps/a-svc']);
	assert.deepEqual(discoveredDirs(workspace("packages:\n  - '{apps,libs}/*'\n  - '!apps/web'\n", dirs)), ['.', 'apps/a-svc', 'libs/b']);
});

test('wildcards and slashes inside a brace list are expanded', () => {
	const dirs = ['apps/a-svc', 'apps/web', 'libs/b', 'tools/c'];
	assert.deepEqual(discoveredDirs(workspace("packages:\n  - 'apps/{*-svc,web}'\n", dirs)), ['.', 'apps/a-svc', 'apps/web']);
	assert.deepEqual(discoveredDirs(workspace("packages:\n  - '{libs/*,tools/c}'\n", dirs)), ['.', 'libs/b', 'tools/c']);
});

test('packages with the same name get names that tell them apart', () => {
	const root = workspace('packages:\n  - apps/*\n', []);
	for (const dir of ['apps/one', 'apps/two']) {
		fs.mkdirSync(path.join(root, dir), { recursive: true });
		fs.writeFileSync(path.join(root, dir, 'package.json'), JSON.stringify({ name: 'app', scripts: { dev: 'x' } }));
	}
	const names = discoverPackages(root).map((pkg) => pkg.name);
	assert.deepEqual(names, ['root', 'app (apps/one)', 'app (apps/two)']);
	const configNames = discoverPackages(root).map((pkg) => scriptDebugConfig(pkg, { script: 'dev', command: 'x' }, 'pnpm').name);
	assert.equal(new Set(configNames).size, configNames.length);
});

test('discovers every workspace package and its scripts', () => {
	const names = discoverPackages(FIXTURE).map((pkg) => pkg.name);
	assert.deepEqual(names, ['fixture-monorepo', 'api', 'web', 'worker', '@fixture/shared']);
});

test('detects pnpm from pnpm-workspace.yaml', () => {
	assert.equal(detectPackageManager(FIXTURE), 'pnpm');
});

test('script config runs the package script in its folder and lists the dev tools js-debug should attach to', () => {
	const api = discoverPackages(FIXTURE).find((pkg) => pkg.name === 'api');
	const config = scriptDebugConfig(api, api.scripts[0], 'pnpm');
	assert.equal(config.type, 'node-terminal');
	assert.equal(config.command, 'pnpm run start:dev');
	assert.equal(config.cwd, api.dir);
	assert.deepEqual(config.autoAttachSmartPattern, ['${workspaceFolder}/**', '!**/node_modules/**', '**/$KNOWN_TOOLS$/**', '**/node_modules/{ts-node-dev,vite-node,next,tsx}/**', '**/node_modules/.bin/vite-node']);
	assert.equal(config.env, undefined);
});

test('script names with spaces or quotes are quoted for the shell', () => {
	const pkg = { name: 'x', dir: '/x' };
	assert.equal(scriptDebugConfig(pkg, { script: 'test e2e', command: 'x' }, 'pnpm').command, "pnpm run 'test e2e'");
	assert.equal(scriptDebugConfig(pkg, { script: "it's", command: 'x' }, 'pnpm').command, "pnpm run 'it'\\''s'");
});

test('Temporal worker packages get TEMPORAL_DEBUG=1', () => {
	const worker = discoverPackages(FIXTURE).find((pkg) => pkg.name === 'worker');
	assert.deepEqual(scriptDebugConfig(worker, worker.scripts[0], 'pnpm').env, { TEMPORAL_DEBUG: '1' });
});

test('a Vite dev script opens Chrome on the Local URL that Vite prints, and stops with it', () => {
	const web = discoverPackages(FIXTURE).find((pkg) => pkg.name === 'web');
	const action = scriptDebugConfig(web, web.scripts.find((entry) => entry.script === 'dev'), 'pnpm').serverReadyAction;
	assert.equal(action.action, 'debugWithChrome');
	assert.equal(action.webRoot, web.dir);
	assert.equal(action.killOnServerStop, true);
	const pattern = new RegExp(action.pattern);
	assert.equal(pattern.exec('  ➜  Local:   http://localhost:5174/')[1], 'http://localhost:5174/');
	assert.equal(pattern.exec('  ➜  Local:   http://localhost:5174/base/')[1], 'http://localhost:5174/base/');
	assert.equal(pattern.exec('  ➜  Local:   http://localhost:5174')[1], 'http://localhost:5174');
	assert.equal(pattern.exec('Nest application is running on: http://localhost:3000'), null);
	assert.equal(pattern.exec('  ➜  Network: http://192.168.0.2:5174/'), null);
});

test('a Local URL whose host follows user info does not open Chrome', () => {
	const web = discoverPackages(FIXTURE).find((pkg) => pkg.name === 'web');
	const { pattern } = scriptDebugConfig(web, web.scripts.find((entry) => entry.script === 'dev'), 'pnpm').serverReadyAction;
	assert.equal(new RegExp(pattern).exec('Local: http://localhost:5173@evil.example/'), null);
});

test('the only Vite app of a folder opens Chrome on any port', () => {
	const { web } = viteTriggers({ web: { config: 'export default { server: { port: 3000 } };' } });
	assert.equal(web(3000), true);
	assert.equal(web(3001), true);
});

test('with a second Vite app, a certain port matches only itself', () => {
	const cases = [
		['literal server.port', { config: 'export default { server: { host: true, port: 3000 } };' }],
		['literal as the last entry on its line', { config: 'export default defineConfig(() => ({\n\tserver: {\n\t\tport: 3000\n\t}\n}));' }],
		['module.exports', { config: 'module.exports = { server: { port: 3000 } };' }],
		['typed arrow function', { config: 'export default defineConfig(async ({ mode }: ConfigEnv): UserConfig => ({ server: { port: 3000 } }));' }],
		['another port in a comment', { config: 'export default { server: {\n// port: 8080,\n/* port: 1 */ port: 3000 } };' }],
		['a port inside a string', { config: 'export default { base: "http://x/{port: 1}", server: { port: 3000 } };' }],
		['--port over vite.config', { dev: 'vite --port 3000', config: 'export default { server: { port: 4000 } };' }],
		['--port=', { dev: 'vite dev --port=3000' }],
		['--port inside quotes', { dev: 'concurrently "json-server --port 4000 db.json" "vite --port 3000"' }]
	];
	for (const extension of ['js', 'mjs', 'ts', 'cjs', 'mts', 'cts']) {
		cases.push([`vite.config.${extension}`, { config: 'export default { server: { port: 3000 } };', file: `vite.config.${extension}` }]);
	}
	for (const [name, app] of cases) {
		const { web, admin } = viteTriggers({ web: app, admin: { dev: 'vite --port 5175' } });
		assert.deepEqual([web(3000), web(3001), web(30001), web(5175)], [true, false, false, false], name);
		assert.deepEqual([admin(5175), admin(3000)], [true, false], name);
	}
});

test('with a second Vite app, an uncertain port matches every port but the certain one of the other app while that runs', () => {
	const literal = 'export default { server: { port: 3000 } };';
	const cases = [
		['no config', {}],
		['only hmr.port', { config: 'export default { server: { hmr: { port: 3000 } } };' }],
		['hmr.port and server.port', { config: 'export default { server: { hmr: { port: 24678 }, port: 3000 } };' }],
		['proxy target port', { config: 'export default { server: { proxy: { "/api": { target: { host: "x", port: 3000 } } } } };' }],
		['port from the environment', { config: 'export default { server: { port: Number(process.env.PORT) || 3000 } };' }],
		['number followed by a sum', { config: 'export default { server: { port: 3000 + offset } };' }],
		['port constant', { config: 'const port = 3000; export default { server: { port } };' }],
		['preview.port', { config: 'export default { preview: { port: 3000 } };' }],
		['server of another tool', { config: 'export default { test: { server: { port: 3000 } } };' }],
		['a port per branch', { config: 'export default dev ? { server: { port: 3000 } } : { server: { port: 4000 } };' }],
		['plugin options', { config: 'export default { plugins: [mock({ server: { port: 3000 } })] };' }],
		['a call argument outside the exported object', { config: 'start({ server: { port: 3000 } }); export default {};' }],
		['one of several returned objects', { config: 'export default defineConfig(({ mode }) => { if (mode === "x") return {}; return { server: { port: 3000 } }; });' }],
		['mergeConfig', { config: 'export default mergeConfig(base, { server: { port: 3000 } });' }],
		['spread after the port', { config: 'export default { server: { port: 3000, ...shared } };' }],
		['port set later', { config: 'module.exports = { server: { port: 3000 } }; module.exports.server.port = 3001;' }],
		['a second port', { config: 'export default { server: { port: 3000 }, preview: { port: 4173 } };' }],
		['--config', { dev: 'vite --config vite.dev.ts', config: literal }],
		['-c', { dev: 'vite -c vite.dev.ts', config: literal }],
		['another root folder', { dev: 'vite ./app', config: literal }],
		['cd first', { dev: 'cd app && vite', config: literal }],
		['--port from a variable', { dev: 'vite --port $PORT', config: literal }],
		['--port of another command', { dev: 'concurrently "json-server --port 3000 db.json" "vite"' }],
		['--port of a chained command', { dev: 'json-server --port 3000 & vite' }]
	];
	for (const [name, app] of cases) {
		const { web } = viteTriggers({ web: app, admin: { dev: 'vite --port 5175' } });
		assert.deepEqual([web(3000, ['admin']), web(5173, ['admin']), web(51750, ['admin']), web(5175, ['admin']), web(5175)], [true, true, true, false, true], name);
	}
	const { web, admin } = viteTriggers({ web: {}, admin: {} });
	assert.deepEqual([web(5173), web(5174), admin(5173), admin(5174)], [true, true, true, true]);
});

test('an app with no readable port opens Chrome on the port another app is set to, while that app is not running', () => {
	const { web } = viteTriggers({ web: {}, admin: { config: 'export default { server: { port: 5173 } };' } });
	assert.equal(web(5173), true);
	assert.equal(web(5173, ['web']), true);
	assert.equal(web(5173, ['admin']), false);
	assert.equal(web(5174, ['admin']), true);
});

test('Vite apps in different workspace folders keep to their own certain ports', () => {
	function literal(port) {
		return { config: `export default { server: { port: ${port} } };` };
	}
	const packages = [...discoverPackages(viteRoot({ web: literal(3000) })), ...discoverPackages(viteRoot({ admin: literal(3001) }))];
	const before = triggersOf(packages);
	assert.deepEqual([before.web(3001), before.admin(3000)], [true, true]);
	noteSharedLocalUrls(packages);
	const { web, admin } = triggersOf(packages);
	assert.deepEqual([web(3000), web(3001), admin(3000), admin(3001)], [true, false, false, true]);
});

test('a package that runs vite without depending on it counts as a Vite app', () => {
	const literal = 'export default { server: { port: 3000 } };';
	const { web, admin } = viteTriggers({ web: { config: literal }, admin: { dependencies: { react: '19' }, config: literal.replace('3000', '3001') } });
	assert.deepEqual([web(3000), web(3001), admin(3000), admin(3001)], [true, false, false, true]);
});

test('one Vite app that is found through two workspace folders still opens Chrome on any port', () => {
	const root = viteRoot({ web: { config: 'export default { server: { port: 3000 } };' } });
	const packages = [...discoverPackages(root), ...discoverPackages(path.join(root, 'apps', 'web'))];
	noteSharedLocalUrls(packages);
	assert.equal(triggersOf(packages).web(3001), true);
});

test('next to Next.js or Storybook, a certain Vite port matches only itself and an uncertain one any port', () => {
	const config = 'export default { server: { port: 3001 } };';
	const cases = [
		['Next.js dependency', { docs: { dependencies: { next: '15' }, dev: 'node server.js' } }],
		['Next.js script', { docs: { dependencies: { react: '19' }, dev: 'next dev' } }],
		['Storybook dependency', { docs: { dependencies: { storybook: '9' }, dev: 'node sb.js' } }]
	];
	for (const [name, others] of cases) {
		const certain = viteTriggers({ web: { config }, ...others }).web;
		assert.deepEqual([certain(3001), certain(3000)], [true, false], name);
		assert.equal(viteTriggers({ web: {}, ...others }).web(5173), true, name);
	}
	const { web } = viteTriggers({ web: { config, scripts: { storybook: 'storybook dev -p 6006' } } });
	assert.deepEqual([web(3001), web(6006)], [true, false]);
});

test('a running script keeps its key when a package with the same name appears', () => {
	const root = workspace('packages:\n  - apps/*\n', ['apps/api']);
	write(root, 'apps/api/package.json', { name: 'api', scripts: { build: 'x', dev: 'x' } });
	const folder = folderAt(root);
	const before = scriptItems(folder, discoverPackages(root)).find((item) => item.name === 'api › dev');
	const session = scriptDebugConfig(before.pkg, before.entry, 'pnpm');
	assert.equal(serviceKey(folder, [before], session.name, session), before.key);
	write(root, 'apps/api2/package.json', { name: 'api', scripts: { dev: 'x' } });
	const after = scriptItems(folder, discoverPackages(root));
	const renamed = after.find((item) => item.name === 'api (apps/api) › dev');
	assert.equal(renamed.key, before.key);
	assert.equal(serviceKey(folder, after, session.name, session), before.key);
	assert.equal(serviceKey(folder, after, renamed.name), before.key);
	const copy = after.find((item) => item.pkg.relativeDir === 'apps/api2');
	assert.notEqual(copy.key, before.key);
	assert.equal(serviceKey(folder, after, 'api › dev', { ...session, cwd: copy.pkg.dir }), copy.key);
	assert.notEqual(scriptKey(folderAt('/other'), before.pkg.dir, 'dev'), before.key);
	assert.equal(serviceKey(folder, after, 'my config', { cwd: before.pkg.dir }), configKey(folder, 'my config'));
	const ownConfiguration = { cwd: before.pkg.dir, command: 'pnpm run dev' };
	assert.equal(serviceKey(folder, after, 'my config', ownConfiguration), configKey(folder, 'my config'));
	assert.equal(serviceKey(undefined, [], 'x'), configKey(undefined, 'x'));
});

test('deleting a package folder or a folder above it counts as a change, other folders do not', () => {
	const dirs = [];
	const root = workspace('packages:\n  - apps/*\n', ['apps/api']);
	write(root, 'apps/bad/package.json', '{');
	discoverPackages(root, [], dirs);
	for (const [deleted, expected] of [['apps/api', true], ['apps/bad', true], ['apps', true], ['apps/ap', false], ['apps/api/dist', false]]) {
		assert.equal(containsAny(path.join(root, deleted), dirs), expected, deleted);
	}
});

test('a byte order mark at the start of launch.json is skipped', () => {
	const root = tempDir();
	write(root, '.vscode/launch.json', '\uFEFF{"configurations":[{"name":"n"}]}');
	assert.deepEqual(readLaunch(root).configurations, [{ name: 'n' }]);
});

test('vite.config files are looked up in the order js, mjs, ts, cjs, mts, cts', () => {
	const order = ['js', 'mjs', 'ts', 'cjs', 'mts', 'cts'];
	for (let first = 0; first < order.length - 1; first++) {
		const root = workspace('packages:\n  - apps/*\n', []);
		write(root, 'package.json', { name: 'v', scripts: { dev: 'vite' } });
		order.slice(first).forEach((extension, index) => write(root, `vite.config.${extension}`, `export default { server: { port: ${3000 + index} } };`));
		assert.equal(discoverPackages(root)[0].viteConfigPort, 3000, order[first]);
	}
});

test('Vite dev detection covers chained and quoted vite, not vite build or preview', () => {
	for (const command of ['vite', 'vite dev', 'vite serve --host', 'pnpm build:lib && vite', 'concurrently "vite" "tsc -w"', "concurrently 'vite --port 3000' x", 'node_modules/.bin/vite', 'cross-env A=1 vite', 'A=1 vite', 'vite --mode preview', 'vite build && vite', 'tsc -w & vite']) {
		assert.equal(isViteDevScript({ command }), true, command);
	}
	for (const command of ['vite build', 'vite preview', 'tsc && vite build', 'vite-node src/x.ts', 'vitest', 'vite optimize', 'vite --mode production build', 'vite -c x.ts build', 'cd packages/vite && tsc -w', 'cd vite && tsc -w', 'node tools/vite', 'concurrently "vite build --watch" "tsc -w"']) {
		assert.equal(isViteDevScript({ command }), false, command);
	}
});

test('a group is written to .vscode/launch.json and hidden from git', () => {
	const repo = gitRepoFrom(FIXTURE);
	const { config, compound } = apiGroup(repo);
	assert.equal(prepareLaunchFile(repo), undefined);
	writeGroup(repo, compound, [config]);
	const launch = readLaunch(repo);
	assert.equal(launch.compounds[0].name, 'backend');
	assert.equal(launch.configurations[0].name, config.name);
	const exclude = fs.readFileSync(path.join(repo, '.git', 'info', 'exclude'), 'utf8');
	assert.match(exclude, /^\/\.vscode\/launch\.json$/m);
	assert.equal(gitStatus(repo), '');
	assert.equal(prepareLaunchFile(repo), undefined);
	const lines = fs.readFileSync(path.join(repo, '.git', 'info', 'exclude'), 'utf8').split('\n').filter((line) => line === '/.vscode/launch.json');
	assert.equal(lines.length, 1);
});

test('a folder reached through a symlink still gets a working exclude entry', () => {
	const repo = gitRepoFrom(FIXTURE);
	const link = path.join(tempDir(), 'link');
	fs.symlinkSync(repo, link);
	const { config, compound } = apiGroup(link);
	assert.equal(prepareLaunchFile(link), undefined);
	writeGroup(link, compound, [config]);
	assert.equal(gitStatus(repo), '');
});

test('a group in a monorepo subfolder is excluded by its own path', () => {
	const repo = gitRepoFrom(FIXTURE);
	const sub = path.join(repo, 'apps', 'api');
	assert.equal(prepareLaunchFile(sub), undefined);
	writeGroup(sub, groupCompound('solo', []), []);
	assert.match(fs.readFileSync(path.join(repo, '.git', 'info', 'exclude'), 'utf8'), /^\/apps\/api\/\.vscode\/launch\.json$/m);
	assert.equal(gitStatus(repo), '');
});

test('launch.json is not used when a .gitignore rule re-includes it', () => {
	const repo = gitRepoFrom(FIXTURE, { '.gitignore': '.vscode/*\n!.vscode/launch.json\n' });
	assert.match(prepareLaunchFile(repo), /gitignore/);
	assert.equal(fs.existsSync(path.join(repo, '.vscode', 'launch.json')), false);
});

test('launch.json is not used or rewritten when it is tracked by git', () => {
	const repo = gitRepoFrom(FIXTURE, { '.vscode/launch.json': '{"configurations": []}' });
	assert.match(prepareLaunchFile(repo), /tracked/);
	assert.match(ownershipProblem(repo), /tracked/);
});

test('launch.json is not used when git cannot run inside a repo', () => {
	const repo = gitRepoFrom(FIXTURE);
	const savedPath = process.env.PATH;
	process.env.PATH = '/nonexistent';
	try {
		assert.match(prepareLaunchFile(repo), /git could not be run/);
	} finally {
		process.env.PATH = savedPath;
	}
});

test('launch.json with your own entries, comments or a parse error is left alone', () => {
	const own = gitRepoFrom(FIXTURE);
	fs.mkdirSync(path.join(own, '.vscode'));
	fs.writeFileSync(path.join(own, '.vscode', 'launch.json'), '{"configurations": [{"name": "mine", "type": "node", "request": "launch"}]}');
	assert.match(prepareLaunchFile(own), /entries of your own \(mine\)/);
	fs.writeFileSync(path.join(own, '.vscode', 'launch.json'), '{\n// note\n"configurations": []}');
	assert.match(prepareLaunchFile(own), /comments/);
	fs.writeFileSync(path.join(own, '.vscode', 'launch.json'), '{ "configurations": [ }');
	assert.match(prepareLaunchFile(own), /could not be parsed/);
	fs.writeFileSync(path.join(own, '.vscode', 'launch.json'), '{"configurations": [{"name": "x", "jbServices": true},]}');
	assert.equal(prepareLaunchFile(own), undefined);
});

test('deleting a group removes its member configs and keeps members other groups use', () => {
	const repo = gitRepoFrom(FIXTURE);
	const { config, compound } = apiGroup(repo);
	prepareLaunchFile(repo);
	writeGroup(repo, compound, [config]);
	writeGroup(repo, groupCompound('other', [config.name]), [config]);
	removeGroup(repo, 'backend');
	assert.deepEqual(readLaunch(repo).configurations.map((entry) => entry.name), [config.name]);
	removeGroup(repo, 'other');
	assert.deepEqual(readLaunch(repo).configurations, []);
});

test('a folder whose path has glob characters gets an escaped exclude entry that git honours', () => {
	const repo = gitRepoFrom(FIXTURE);
	for (const name of ['a[1]', 'b*', 'c?', 'd!', 'e#']) {
		const sub = path.join(repo, name);
		fs.mkdirSync(sub);
		assert.equal(prepareLaunchFile(sub), undefined, name);
		writeGroup(sub, groupCompound('solo', []), []);
		assert.equal(gitStatus(repo), '', name);
	}
	assert.match(fs.readFileSync(path.join(repo, '.git', 'info', 'exclude'), 'utf8'), /^\/a\\\[1\\\]\/\.vscode\/launch\.json$/m);
});

test('the exclude line is taken out again when git still does not ignore launch.json', () => {
	const repo = gitRepoFrom(FIXTURE, { '.gitignore': '.vscode/*\n!.vscode/launch.json\n' });
	const excludeFile = path.join(repo, '.git', 'info', 'exclude');
	const before = fs.readFileSync(excludeFile, 'utf8');
	assert.match(prepareLaunchFile(repo), /gitignore/);
	assert.equal(fs.readFileSync(excludeFile, 'utf8'), before);
});

test('the exclude line is taken out again when .vscode is not writable', { skip: process.getuid && process.getuid() === 0 }, () => {
	const repo = gitRepoFrom(FIXTURE);
	const excludeFile = path.join(repo, '.git', 'info', 'exclude');
	const before = fs.readFileSync(excludeFile, 'utf8');
	fs.mkdirSync(path.join(repo, '.vscode'));
	fs.chmodSync(path.join(repo, '.vscode'), 0o555);
	assert.match(prepareLaunchFile(repo), /not writable/);
	fs.chmodSync(path.join(repo, '.vscode'), 0o755);
	assert.equal(fs.readFileSync(excludeFile, 'utf8'), before);
});

test('a folder whose name starts with a space gets a working exclude entry', () => {
	const repo = gitRepoFrom(FIXTURE);
	const sub = path.join(repo, ' lead');
	fs.mkdirSync(sub);
	assert.equal(prepareLaunchFile(sub), undefined);
	writeGroup(sub, groupCompound('solo', []), []);
	assert.equal(gitStatus(repo), '');
});

test('a link to a subfolder of a repo uses the exclude file of that repo', () => {
	const repo = gitRepoFrom(FIXTURE);
	const link = path.join(tempDir(), 'link');
	fs.symlinkSync(path.join(repo, 'apps', 'api'), link);
	assert.equal(prepareLaunchFile(link), undefined);
	writeGroup(link, groupCompound('solo', []), []);
	assert.equal(gitStatus(repo), '');
	const tracked = gitRepoFrom(FIXTURE, { 'apps/api/.vscode/launch.json': '{"configurations": []}' });
	const trackedLink = path.join(tempDir(), 'link');
	fs.symlinkSync(path.join(tracked, 'apps', 'api'), trackedLink);
	assert.match(ownershipProblem(trackedLink), /tracked/);
});

test('a .vscode folder that is a symbolic link is refused, with and without git', () => {
	for (const folder of [tempDir(), gitRepoFrom(FIXTURE)]) {
		fs.symlinkSync(tempDir(), path.join(folder, '.vscode'));
		assert.match(prepareLaunchFile(folder), /^\.vscode is a symbolic link/);
		assert.match(ownershipProblem(folder), /^\.vscode is a symbolic link/);
	}
});

test('a launch.json that is a symbolic link is refused, also when it dangles', () => {
	const repo = gitRepoFrom(FIXTURE);
	const outside = path.join(tempDir(), 'target.json');
	fs.mkdirSync(path.join(repo, '.vscode'));
	fs.symlinkSync(outside, path.join(repo, '.vscode', 'launch.json'));
	assert.match(prepareLaunchFile(repo), /symbolic link/);
	fs.writeFileSync(outside, '{"configurations": []}');
	assert.match(ownershipProblem(repo), /symbolic link/);
});

test('an empty launch.json counts as no launch.json', () => {
	const repo = gitRepoFrom(FIXTURE);
	fs.mkdirSync(path.join(repo, '.vscode'));
	fs.writeFileSync(path.join(repo, '.vscode', 'launch.json'), '  \n');
	assert.deepEqual(readLaunch(repo).configurations, []);
	assert.equal(prepareLaunchFile(repo), undefined);
});

test('launch.json comments and trailing commas are tolerated, commas and slashes inside strings survive', () => {
	const text = '{\n// note\n"configurations": [{"name": "a, }", "url": "http://x//y", "pattern": "port ([0-9,]+)"},], /* c */ "compounds": []}';
	const parsed = JSON.parse(stripCommentsAndTrailingCommas(text));
	assert.equal(parsed.configurations[0].url, 'http://x//y');
	assert.equal(parsed.configurations[0].name, 'a, }');
	assert.equal(parsed.configurations[0].pattern, 'port ([0-9,]+)');
});

// A debugger whose starts wait for release(name) while they are held, and whose stops wait for endAll() while holdStops is set.
function fakeDebugger(names) {
	const refs = names.map((name) => ({ key: name, name }));
	const held = new Map();
	const live = new Map();
	const stopping = [];
	const fake = { refs, starts: [], modes: [], holdStarts: [], holdStops: false, startResult: true, lifecycle: undefined };
	fake.open = (name, noDebug = false) => {
		const session = { id: `${name}#${fake.starts.length}`, name };
		live.set(session.id, session);
		fake.lifecycle.sessionStarted(name, session, noDebug);
		return session;
	};
	fake.end = (session) => {
		if (live.delete(session.id)) fake.lifecycle.sessionEnded(session);
	};
	fake.release = (name) => held.get(name)();
	fake.endAll = () => stopping.splice(0).forEach(fake.end);
	fake.live = () => [...live.values()].map((session) => session.name);
	fake.lifecycle = createLifecycle({
		start: async (target, noDebug) => {
			fake.starts.push(target.join('+'));
			fake.modes.push(noDebug);
			const results = target.map(async (name) => {
				if (fake.holdStarts.includes(name)) await new Promise((resolve) => held.set(name, resolve));
				if (fake.startResult) fake.open(name, noDebug);
			});
			await Promise.all(results);
			return fake.startResult;
		},
		stop: (session) => (fake.holdStops ? stopping.push(session) : queueMicrotask(() => fake.end(session))),
		onChange: () => {},
		stopTimeoutMs: 50
	});
	fake.startEach = (list = refs) => fake.lifecycle.startEach(list, (ref) => [ref.name], () => false);
	fake.startCompound = () => fake.lifecycle.startTogether(refs, names, false);
	fake.restart = (list = refs) => fake.lifecycle.restart(list, (ref) => [ref.name]);
	return fake;
}

function settle() {
	return new Promise((resolve) => setImmediate(resolve));
}

test('stopping a group while its first member starts stops that member and never starts the others', async () => {
	for (const stop of [(fake) => fake.lifecycle.stopServices(['a', 'b', 'c']), (fake) => fake.lifecycle.cancel()]) {
		const fake = fakeDebugger(['a', 'b', 'c']);
		fake.holdStarts = ['a'];
		const start = fake.startEach();
		assert.equal(fake.lifecycle.isStarting('a'), true);
		await stop(fake);
		fake.release('a');
		assert.equal(await start, true);
		await settle();
		assert.deepEqual([fake.starts, fake.live()], [['a'], []]);
		fake.holdStarts = [];
		await fake.startEach();
		await settle();
		assert.deepEqual(fake.live(), ['a', 'b', 'c']);
	}
});

test('stopping one waiting member of a group leaves the others alone', async () => {
	const fake = fakeDebugger(['a', 'b', 'c']);
	fake.holdStarts = ['a'];
	const start = fake.startEach();
	await fake.lifecycle.stopServices(['b']);
	fake.release('a');
	await start;
	await settle();
	assert.deepEqual(fake.live(), ['a', 'c']);
});

test('a member started on its own while it waits in a group starts once', async () => {
	const fake = fakeDebugger(['a', 'b']);
	fake.holdStarts = ['a'];
	const start = fake.startEach();
	await fake.startEach([fake.refs[1]]);
	fake.release('a');
	await start;
	assert.deepEqual(fake.starts, ['a', 'b']);
});

test('a waiting member that starts running in another way is not started again', async () => {
	const fake = fakeDebugger(['a', 'b']);
	fake.holdStarts = ['a'];
	const start = fake.startEach();
	fake.open('b');
	fake.release('a');
	await start;
	assert.deepEqual(fake.starts, ['a']);
});

test('a stop leaves nothing behind that ends a later start', async () => {
	const compound = fakeDebugger(['a', 'b']);
	compound.holdStarts = ['b'];
	const start = compound.startCompound();
	await settle();
	await compound.lifecycle.stopServices(['a', 'b']);
	await compound.lifecycle.stopServices(['a', 'b']);
	compound.release('b');
	await start;
	await settle();
	assert.deepEqual(compound.live(), []);
	assert.deepEqual(['a', 'b'].filter(compound.lifecycle.isActive), []);
	compound.open('b');
	await settle();
	assert.deepEqual(compound.live(), ['b']);
	await compound.lifecycle.stopServices(['b']);
	await compound.startEach([compound.refs[0]]);
	await settle();
	assert.deepEqual(compound.live(), ['a']);

	const failing = fakeDebugger(['a']);
	failing.holdStarts = ['a'];
	failing.startResult = false;
	const failed = failing.startEach();
	await failing.lifecycle.stopServices(['a']);
	failing.release('a');
	assert.equal(await failed, true);
	failing.holdStarts = [];
	assert.equal(await failing.startEach(), false);
	failing.startResult = true;
	await failing.startEach();
	await settle();
	assert.deepEqual(failing.live(), ['a']);
});

test('Stop and Stop all while a restart waits for the old session keep the service stopped', async () => {
	for (const stop of [(fake) => fake.lifecycle.stopServices(['a']), (fake) => fake.lifecycle.cancel()]) {
		const fake = fakeDebugger(['a']);
		await fake.startEach();
		fake.holdStops = true;
		const restart = fake.restart();
		const stopped = stop(fake);
		fake.endAll();
		await Promise.all([restart, stopped]);
		await settle();
		assert.deepEqual([fake.starts, fake.live()], [['a'], []]);
		assert.deepEqual((await restart).stuck, []);
	}
});

test('a restart starts the same members again in the mode they ran in', async () => {
	const fake = fakeDebugger(['a', 'b']);
	fake.open('a', true);
	fake.open('b', false);
	assert.deepEqual(await fake.restart(), { stuck: [], started: true });
	assert.deepEqual([fake.starts, fake.modes, fake.live()], [['a', 'b'], [true, false], ['a', 'b']]);
});

test('a restart gives up on a session that does not stop in time', async () => {
	const fake = fakeDebugger(['a']);
	await fake.startEach();
	fake.holdStops = true;
	assert.deepEqual(await fake.restart(), { stuck: fake.refs, started: false });
	assert.deepEqual([fake.starts, fake.lifecycle.isActive('a')], [['a'], true]);
	fake.endAll();
	assert.equal(fake.lifecycle.isActive('a'), false);
});

test('a start after Stop lets a member that is still starting go on', async () => {
	const fake = fakeDebugger(['a', 'b']);
	fake.holdStarts = ['a'];
	const first = fake.startEach();
	await fake.lifecycle.stopServices(['a', 'b']);
	assert.equal(fake.lifecycle.resume(['a', 'b']), true);
	assert.equal(fake.lifecycle.resume(['a', 'b']), false);
	const second = fake.startEach(fake.refs.filter((ref) => !fake.lifecycle.isBusy(ref.key)));
	fake.release('a');
	await Promise.all([first, second]);
	await settle();
	assert.deepEqual([fake.starts, fake.live()], [['a', 'b'], ['b', 'a']]);
});

test('one member that fails to start does not keep the others from starting', async () => {
	const fake = fakeDebugger(['a', 'b']);
	const start = fake.lifecycle.startEach(fake.refs, (ref) => {
		if (ref.name === 'a') throw new Error('a is broken');
		return [ref.name];
	}, () => false);
	await assert.rejects(start, /a is broken/);
	assert.deepEqual([fake.live(), fake.lifecycle.isActive('a')], [['b'], false]);
});

test('a compound member that ends while another member is still starting can start again', async () => {
	const fake = fakeDebugger(['a', 'b']);
	fake.holdStarts = ['b'];
	const compound = fake.startCompound();
	await settle();
	await fake.lifecycle.stopServices(['a']);
	assert.deepEqual([fake.lifecycle.isBusy('a'), fake.lifecycle.isStarting('b')], [false, true]);
	await fake.startEach([fake.refs[0]]);
	fake.release('b');
	await compound;
	await settle();
	assert.deepEqual([fake.starts, fake.live()], [['a+b', 'a'], ['a', 'b']]);
});
