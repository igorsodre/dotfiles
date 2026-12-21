const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const os = require('os');
const path = require('path');
const childProcess = require('child_process');

const LIB = path.join(__dirname, '..', '..', 'extension', 'jb-services', 'lib');
const { discoverPackages, detectPackageManager, readPnpmWorkspacePatterns } = require(path.join(LIB, 'discovery'));
const { scriptDebugConfig, isViteDevScript, groupCompound } = require(path.join(LIB, 'configs'));
const { writeGroup, removeGroup, prepareLaunchFile, ownershipProblem, readLaunch, stripJsonComments } = require(path.join(LIB, 'launchFile'));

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

test('expands globs inside a path segment, brace lists and exclusions', () => {
	const dirs = ['apps/a-svc', 'apps/web', 'libs/b'];
	assert.deepEqual(discoveredDirs(workspace('packages:\n  - apps/*-svc\n', dirs)), ['.', 'apps/a-svc']);
	assert.deepEqual(discoveredDirs(workspace("packages:\n  - '{apps,libs}/*'\n  - '!apps/web'\n", dirs)), ['.', 'apps/a-svc', 'libs/b']);
});

test('discovers every workspace package and its scripts', () => {
	const names = discoverPackages(FIXTURE).map((pkg) => pkg.name);
	assert.deepEqual(names, ['fixture-monorepo', 'api', 'web', 'worker', '@fixture/shared']);
});

test('detects pnpm from pnpm-workspace.yaml', () => {
	assert.equal(detectPackageManager(FIXTURE), 'pnpm');
});

test('script config runs the package script in its folder and attaches to known tools like ts-node', () => {
	const api = discoverPackages(FIXTURE).find((pkg) => pkg.name === 'api');
	const config = scriptDebugConfig(api, api.scripts[0], 'pnpm');
	assert.equal(config.type, 'node-terminal');
	assert.equal(config.command, 'pnpm run start:dev');
	assert.equal(config.cwd, api.dir);
	assert.deepEqual(config.autoAttachSmartPattern, ['${workspaceFolder}/**', '!**/node_modules/**', '**/$KNOWN_TOOLS$/**']);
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

test('Vite dev script opens Chrome on a Vite Local URL on any port, not on other services\' URLs', () => {
	const web = discoverPackages(FIXTURE).find((pkg) => pkg.name === 'web');
	const dev = web.scripts.find((entry) => entry.script === 'dev');
	const build = web.scripts.find((entry) => entry.script === 'build');
	const action = scriptDebugConfig(web, dev, 'pnpm').serverReadyAction;
	assert.equal(action.action, 'debugWithChrome');
	assert.equal(action.webRoot, web.dir);
	assert.equal(action.killOnServerStop, true);
	const pattern = new RegExp(action.pattern);
	assert.equal(pattern.exec('  ➜  Local:   http://localhost:5174/')[1], 'http://localhost:5174/');
	assert.equal(pattern.exec('Nest application is running on: http://localhost:3000'), null);
	assert.equal(pattern.exec('  ➜  Local:   http://localhost:5175/')[1], 'http://localhost:5175/');
	assert.equal(pattern.exec('  ➜  Network: http://192.168.0.2:5174/'), null);
	assert.equal(isViteDevScript(web, build), false);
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

test('launch.json comments and trailing commas are tolerated, commas and slashes inside strings survive', () => {
	const text = '{\n// note\n"configurations": [{"name": "a, }", "url": "http://x//y", "pattern": "port ([0-9,]+)"},], /* c */ "compounds": []}';
	const parsed = JSON.parse(stripJsonComments(text));
	assert.equal(parsed.configurations[0].url, 'http://x//y');
	assert.equal(parsed.configurations[0].name, 'a, }');
	assert.equal(parsed.configurations[0].pattern, 'port ([0-9,]+)');
});
