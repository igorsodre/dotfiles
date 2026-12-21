const fs = require('fs');
const path = require('path');

const MAX_DEPTH = 4;
const SKIPPED_DIRS = new Set(['node_modules', '.git', 'dist', 'build', '.turbo', '.next', 'coverage']);

function readJson(file) {
	try {
		return JSON.parse(fs.readFileSync(file, 'utf8'));
	} catch {
		return undefined;
	}
}

function unquote(value) {
	return value.trim().replace(/^(['"])(.*)\1$/, '$2').trim();
}

// Reads the `packages:` list of pnpm-workspace.yaml in block style (any indent) or flow style ([a, b]).
function readPnpmWorkspacePatterns(root) {
	let text;
	try {
		text = fs.readFileSync(path.join(root, 'pnpm-workspace.yaml'), 'utf8');
	} catch {
		return undefined;
	}
	const patterns = [];
	let inPackages = false;
	for (const rawLine of text.split(/\r?\n/)) {
		const line = rawLine.replace(/\s+#.*$/, '');
		if (/^\s*#/.test(line) || !line.trim()) continue;
		const header = line.match(/^packages\s*:\s*(.*)$/);
		if (header) {
			const flow = header[1].match(/^\[(.*)\]\s*$/);
			if (flow) {
				flow[1].split(',').map(unquote).filter(Boolean).forEach((item) => patterns.push(item));
			}
			inPackages = !flow;
			continue;
		}
		if (!inPackages) continue;
		const item = line.match(/^\s*-\s*(.+)$/);
		if (item) {
			patterns.push(unquote(item[1]));
		} else if (/^\S/.test(line)) {
			inPackages = false;
		}
	}
	return patterns.length ? patterns : undefined;
}

function readWorkspacePatterns(root) {
	const pnpm = readPnpmWorkspacePatterns(root);
	if (pnpm) {
		return pnpm;
	}
	const pkg = readJson(path.join(root, 'package.json'));
	if (pkg && Array.isArray(pkg.workspaces)) {
		return pkg.workspaces;
	}
	if (pkg && pkg.workspaces && Array.isArray(pkg.workspaces.packages)) {
		return pkg.workspaces.packages;
	}
	return undefined;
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

function segmentMatcher(part) {
	const alternatives = part.replace(/\{([^}]*)\}/g, (_, list) => `(${list.split(',').map(escapeRegex).join('|')})`);
	const source = alternatives
		.split(/(\([^)]*\))/)
		.map((piece, index) => (index % 2 ? piece : escapeRegex(piece).replace(/\\\*/g, '[^/]*').replace(/\\\?/g, '[^/]')))
		.join('');
	return new RegExp(`^${source}$`);
}

function escapeRegex(text) {
	return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

function expandPattern(root, pattern) {
	const parts = pattern.replace(/^\.\//, '').replace(/\/+$/, '').split('/');
	let current = [root];
	for (const part of parts) {
		const next = [];
		for (const dir of current) {
			if (part === '**') {
				next.push(...walkDirs(dir, MAX_DEPTH));
			} else if (/[*?{]/.test(part)) {
				const matcher = segmentMatcher(part);
				next.push(...listSubdirs(dir).filter((sub) => matcher.test(path.basename(sub))));
			} else {
				next.push(path.join(dir, part));
			}
		}
		current = next;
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

function packageDirs(root) {
	const patterns = readWorkspacePatterns(root);
	const candidates = new Set([root]);
	if (patterns) {
		const excluded = new Set();
		for (const pattern of patterns) {
			if (pattern.startsWith('!')) {
				expandPattern(root, pattern.slice(1)).forEach((dir) => excluded.add(dir));
			} else {
				expandPattern(root, pattern).forEach((dir) => candidates.add(dir));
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

function discoverPackages(root) {
	return packageDirs(root).map((dir) => {
		const pkg = readJson(path.join(dir, 'package.json')) || {};
		return {
			name: pkg.name || path.relative(root, dir) || path.basename(dir),
			dir,
			relativeDir: path.relative(root, dir) || '.',
			scripts: Object.keys(pkg.scripts || {}).map((script) => ({ script, command: pkg.scripts[script] })),
			isTemporalWorker: dependsOn(pkg, '@temporalio/worker'),
			isVite: dependsOn(pkg, 'vite')
		};
	});
}

module.exports = { discoverPackages, detectPackageManager, readPnpmWorkspacePatterns };
