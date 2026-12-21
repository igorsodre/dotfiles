const fs = require('fs');
const path = require('path');
const { isViteDevScript, printsLocalUrl } = require('./configs');
const { readViteConfigPort } = require('./viteConfig');

const MAX_DEPTH = 4;
const MAX_BRACE_PATTERNS = 1000;
const SKIPPED_DIRS = new Set(['node_modules', '.git', 'dist', 'build', '.turbo', '.next', 'coverage']);

function readPackageJson(dir) {
	const pkg = JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf8').replace(/^\uFEFF/, ''));
	if (!isObject(pkg)) throw new Error('it does not contain an object');
	return pkg;
}

function isObject(value) {
	return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

// Reads one YAML scalar from the start of text: quoted, or plain up to a comment or a character in stops.
function readScalar(text, stops) {
	const quoted = text.match(/^'((?:[^']|'')*)'|^"((?:\\.|[^"\\])*)"/);
	if (quoted) {
		const value = quoted[1] === undefined ? quoted[2].replace(/\\(.)/g, '$1') : quoted[1].replace(/''/g, "'");
		return { value, length: quoted[0].length };
	}
	let end = 0;
	while (end < text.length && !stops.includes(text[end]) && !/^\s#/.test(text.slice(end, end + 2))) end++;
	return { value: text.slice(0, end).trim(), length: end };
}

function readFlowList(text) {
	const items = [];
	let rest = text.slice(1);
	for (;;) {
		rest = rest.replace(/^(?:[\s,]+|#.*)+/, '');
		if (!rest || rest[0] === ']') return items;
		const { value, length } = readScalar(rest, ',]\n');
		if (value) items.push(value);
		rest = rest.slice(Math.max(length, 1));
	}
}

function readBlockList(text) {
	const items = [];
	for (const line of text.split(/\r?\n/)) {
		if (/^\s*(#|$)/.test(line)) continue;
		const item = line.match(/^\s*-\s*(.+)$/);
		if (item) items.push(readScalar(item[1], '').value);
		else if (/^\S/.test(line)) break;
	}
	return items.filter(Boolean);
}

function readPnpmWorkspacePatterns(root) {
	let text;
	try {
		text = fs.readFileSync(path.join(root, 'pnpm-workspace.yaml'), 'utf8');
	} catch {
		return undefined;
	}
	const header = text.match(/^packages[ \t]*:/m);
	if (!header) return undefined;
	const body = text.slice(header.index + header[0].length).replace(/^(?:\s+|#.*)+/, (skipped) => (skipped.includes('\n') ? '\n' : ''));
	const patterns = body.trimStart().startsWith('[') ? readFlowList(body.trimStart()) : readBlockList(body);
	return patterns.length ? patterns : undefined;
}

function readWorkspacePatterns(root) {
	const pnpm = readPnpmWorkspacePatterns(root);
	if (pnpm) return pnpm;
	let workspaces;
	try {
		workspaces = readPackageJson(root).workspaces;
	} catch {
		return undefined;
	}
	const patterns = isObject(workspaces) ? workspaces.packages : workspaces;
	return Array.isArray(patterns) ? patterns.filter((pattern) => typeof pattern === 'string') : undefined;
}

function listSubdirs(dir) {
	try {
		return fs
			.readdirSync(dir, { withFileTypes: true })
			.filter((entry) => entry.isDirectory() && !SKIPPED_DIRS.has(entry.name))
			.map((entry) => path.join(dir, entry.name));
	} catch {
		return [];
	}
}

// Braces are expanded before the pattern is split on `/`, so a brace list may hold `/`, `*` or another list.
function expandBraces(pattern, errors) {
	const expanded = new Set();
	const waiting = [pattern];
	while (waiting.length) {
		const next = waiting.pop();
		const match = next.match(/\{([^{}]*)\}/);
		if (match) {
			const before = next.slice(0, match.index);
			const after = next.slice(match.index + match[0].length);
			waiting.push(...match[1].split(',').reverse().map((choice) => `${before}${choice}${after}`));
		} else if (expanded.size === MAX_BRACE_PATTERNS) {
			errors.push(`The workspace pattern "${pattern}" stands for more than ${MAX_BRACE_PATTERNS} patterns; only the first ${MAX_BRACE_PATTERNS} are used.`);
			break;
		} else {
			expanded.add(next);
		}
	}
	return [...expanded];
}

function segmentMatcher(part) {
	const source = part.replace(/\[([!^]?)([^\]]+)\]|[*?]|[.+^${}()|[\]\\]/g, (token, negated, characters) => {
		if (characters) return `[${negated ? '^' : ''}${characters.replace(/[\\[^]/g, '\\$&')}]`;
		if (token === '*') return '[^/]*';
		return token === '?' ? '[^/]' : `\\${token}`;
	});
	return new RegExp(`^${source}$`);
}

function expandPattern(root, pattern, errors) {
	return expandBraces(pattern, errors).flatMap((single) => expandSinglePattern(root, single));
}

function expandSinglePattern(root, pattern) {
	const parts = pattern.replace(/^\.\//, '').replace(/\/+$/, '').split('/');
	let current = [root];
	for (const part of parts) {
		const next = [];
		for (const dir of current) {
			if (part === '**') {
				next.push(...walkDirs(dir, MAX_DEPTH));
			} else if (/[*?[]/.test(part)) {
				const matcher = segmentMatcher(part);
				next.push(...listSubdirs(dir).filter((sub) => matcher.test(path.basename(sub))));
			} else {
				next.push(path.join(dir, part));
			}
		}
		current = [...new Set(next)];
	}
	return current;
}

function walkDirs(dir, depth) {
	const found = [dir];
	if (depth === 0) {
		return found;
	}
	for (const sub of listSubdirs(dir)) {
		found.push(...walkDirs(sub, depth - 1));
	}
	return found;
}

function packageDirs(root, errors) {
	const patterns = readWorkspacePatterns(root);
	const candidates = new Set([root]);
	if (patterns) {
		const excluded = new Set();
		for (const pattern of patterns) {
			if (pattern.startsWith('!')) {
				expandPattern(root, pattern.slice(1), errors).forEach((dir) => excluded.add(dir));
			} else {
				expandPattern(root, pattern, errors).forEach((dir) => candidates.add(dir));
			}
		}
		excluded.forEach((dir) => candidates.delete(dir));
	} else {
		walkDirs(root, 2).forEach((dir) => candidates.add(dir));
	}
	return [...candidates].filter((dir) => fs.existsSync(path.join(dir, 'package.json'))).sort();
}

function detectPackageManager(root) {
	if (fs.existsSync(path.join(root, 'pnpm-lock.yaml')) || fs.existsSync(path.join(root, 'pnpm-workspace.yaml'))) {
		return 'pnpm';
	}
	if (fs.existsSync(path.join(root, 'yarn.lock'))) {
		return 'yarn';
	}
	if (fs.existsSync(path.join(root, 'bun.lockb')) || fs.existsSync(path.join(root, 'bun.lock'))) {
		return 'bun';
	}
	return 'npm';
}

function dependsOn(pkg, name) {
	return Boolean((pkg.dependencies && pkg.dependencies[name]) || (pkg.devDependencies && pkg.devDependencies[name]));
}

function describePackage(root, dir) {
	const pkg = readPackageJson(dir);
	const scripts = isObject(pkg.scripts) ? pkg.scripts : {};
	const packageName = (typeof pkg.name === 'string' && pkg.name) || path.relative(root, dir) || path.basename(dir);
	const entries = Object.keys(scripts).map((script) => ({ script, command: String(scripts[script]) }));
	const isViteApp = entries.some(isViteDevScript);
	return {
		name: packageName,
		packageName,
		dir,
		relativeDir: path.relative(root, dir) || '.',
		scripts: entries,
		isTemporalWorker: dependsOn(pkg, '@temporalio/worker'),
		isViteApp,
		hasOtherLocalUrl: dependsOn(pkg, 'next') || dependsOn(pkg, 'storybook') || entries.some(printsLocalUrl),
		viteConfigPort: isViteApp ? readViteConfigPort(dir) : undefined
	};
}

function nameDuplicatesByFolder(packages) {
	const counts = new Map();
	packages.forEach((pkg) => counts.set(pkg.packageName, (counts.get(pkg.packageName) || 0) + 1));
	for (const pkg of packages) {
		if (counts.get(pkg.packageName) > 1) pkg.name = `${pkg.packageName} (${pkg.relativeDir})`;
	}
}

// Tells every Vite app whether another script in these packages can print a "Local:" line too.
function noteSharedLocalUrls(packages) {
	const apps = packages.filter((pkg) => pkg.isViteApp);
	const shared = new Set(apps.map((pkg) => pkg.dir)).size > 1 || packages.some((pkg) => pkg.hasOtherLocalUrl);
	apps.forEach((pkg) => (pkg.sharesLocalUrls = shared));
}

// Problems that do not stop the search are added to errors as text for the panel; dirs gets every package folder, also a broken one.
function discoverPackages(root, errors = [], dirs = []) {
	const packages = [];
	dirs.push(...packageDirs(root, errors));
	for (const dir of dirs) {
		try {
			packages.push(describePackage(root, dir));
		} catch (error) {
			errors.push(`${path.join(path.relative(root, dir), 'package.json')} could not be read: ${error.message}`);
		}
	}
	nameDuplicatesByFolder(packages);
	noteSharedLocalUrls(packages);
	return packages;
}

module.exports = { discoverPackages, noteSharedLocalUrls, detectPackageManager, readPnpmWorkspacePatterns };
