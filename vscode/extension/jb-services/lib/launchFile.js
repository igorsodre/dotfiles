const fs = require('fs');
const path = require('path');
const childProcess = require('child_process');
const { CONFIG_MARKER } = require('./configs');

const LAUNCH_RELATIVE = path.join('.vscode', 'launch.json');

function stripComments(text) {
	let out = '';
	let inString = false;
	for (let i = 0; i < text.length; i++) {
		const char = text[i];
		const next = text[i + 1];
		if (inString) {
			out += char;
			if (char === '\\') {
				out += next;
				i++;
			} else if (char === '"') {
				inString = false;
			}
		} else if (char === '"') {
			inString = true;
			out += char;
		} else if (char === '/' && next === '/') {
			while (i < text.length && text[i] !== '\n') i++;
			out += '\n';
		} else if (char === '/' && next === '*') {
			i += 2;
			while (i < text.length && !(text[i] === '*' && text[i + 1] === '/')) i++;
			i++;
		} else {
			out += char;
		}
	}
	return out;
}

function stripTrailingCommas(text) {
	let out = '';
	let inString = false;
	for (let i = 0; i < text.length; i++) {
		const char = text[i];
		if (inString) {
			out += char;
			if (char === '\\') {
				out += text[i + 1];
				i++;
			} else if (char === '"') {
				inString = false;
			}
			continue;
		}
		if (char === '"') {
			inString = true;
		} else if (char === ',') {
			let j = i + 1;
			while (j < text.length && /\s/.test(text[j])) j++;
			if (text[j] === '}' || text[j] === ']') continue;
		}
		out += char;
	}
	return out;
}

function stripCommentsAndTrailingCommas(text) {
	return stripTrailingCommas(stripComments(text));
}

function launchPath(folder) {
	return path.join(folder, LAUNCH_RELATIVE);
}

function readLaunch(folder) {
	const file = launchPath(folder);
	const text = fs.existsSync(file) ? fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '') : '';
	if (!stripComments(text).trim()) {
		return { version: '0.2.0', configurations: [], compounds: [] };
	}
	const parsed = JSON.parse(stripCommentsAndTrailingCommas(text));
	if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
		throw new Error('launch.json does not contain an object');
	}
	parsed.configurations = Array.isArray(parsed.configurations) ? parsed.configurations.filter(isObject) : [];
	parsed.compounds = Array.isArray(parsed.compounds) ? parsed.compounds.filter(isObject) : [];
	return parsed;
}

function isObject(value) {
	return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function git(folder, args) {
	return childProcess.execFileSync('git', ['-C', folder, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 5000 }).replace(/\r?\n$/, '');
}

function insideGitRepo(folder) {
	let dir = path.resolve(folder);
	for (;;) {
		if (fs.existsSync(path.join(dir, '.git'))) return true;
		const parent = path.dirname(dir);
		if (parent === dir) return false;
		dir = parent;
	}
}

function gitInfo(folder) {
	try {
		const prefix = git(folder, ['rev-parse', '--show-prefix']);
		const gitDir = path.resolve(folder, git(folder, ['rev-parse', '--git-common-dir']));
		return { prefix, gitDir };
	} catch {
		return undefined;
	}
}

function gitSucceeds(folder, args) {
	try {
		git(folder, args);
		return true;
	} catch {
		return false;
	}
}

// A launch.json written by this extension holds only entries that carry CONFIG_MARKER and no comments.
function ownershipProblem(workspaceFolder) {
	const folder = realFolder(workspaceFolder);
	const file = launchPath(folder);
	if (isSymlink(path.dirname(file))) return '.vscode is a symbolic link';
	if (isSymlink(file)) return '.vscode/launch.json is a symbolic link';
	if (!fs.existsSync(file)) return undefined;
	const text = fs.readFileSync(file, 'utf8');
	let launch;
	try {
		launch = readLaunch(folder);
	} catch (error) {
		return `.vscode/launch.json could not be parsed (${error.message})`;
	}
	if (stripComments(text) !== text) {
		return '.vscode/launch.json has comments, and rewriting it would drop them';
	}
	if (insideGitRepo(folder) && gitSucceeds(folder, ['ls-files', '--error-unmatch', LAUNCH_RELATIVE])) {
		return '.vscode/launch.json is tracked by git';
	}
	const foreign = [...launch.configurations, ...launch.compounds].filter((entry) => !entry[CONFIG_MARKER]);
	if (foreign.length) {
		return `.vscode/launch.json has entries of your own (${foreign.map((entry) => entry.name).join(', ')})`;
	}
	try {
		fs.accessSync(file, fs.constants.W_OK);
	} catch {
		return '.vscode/launch.json is not writable';
	}
	return undefined;
}

// git reports paths of the real folder, so a workspace opened through a link has to be resolved first.
function realFolder(folder) {
	try {
		return fs.realpathSync(folder);
	} catch {
		return folder;
	}
}

function isSymlink(file) {
	try {
		return fs.lstatSync(file).isSymbolicLink();
	} catch {
		return false;
	}
}

function escapeGitignore(text) {
	return text.replace(/[[\]*?\\!#]/g, '\\$&');
}

// Returns a function that takes the added line out again, or undefined when the line was already there.
function ensureGitExcluded(folder, info) {
	const entry = `/${escapeGitignore(info.prefix)}.vscode/launch.json`;
	const excludeFile = path.join(info.gitDir, 'info', 'exclude');
	fs.mkdirSync(path.dirname(excludeFile), { recursive: true });
	const existed = fs.existsSync(excludeFile);
	const current = existed ? fs.readFileSync(excludeFile, 'utf8') : '';
	if (current.split(/\r?\n/).includes(entry)) return undefined;
	const separator = current.length > 0 && !current.endsWith('\n') ? '\n' : '';
	fs.appendFileSync(excludeFile, `${separator}${entry}\n`);
	return function undo() {
		if (existed) fs.writeFileSync(excludeFile, current);
		else fs.rmSync(excludeFile, { force: true });
	};
}

// Returns a reason string when launch.json cannot be used as private storage, otherwise undefined.
// On success the file is listed in .git/info/exclude and git confirms that it ignores it.
function prepareLaunchFile(workspaceFolder) {
	const folder = realFolder(workspaceFolder);
	let undo;
	const ownership = ownershipProblem(folder);
	if (ownership) return ownership;
	if (insideGitRepo(folder)) {
		const info = gitInfo(folder);
		if (!info) return 'git could not be run, so .vscode/launch.json cannot be hidden from git';
		if (gitSucceeds(folder, ['ls-files', '--error-unmatch', LAUNCH_RELATIVE])) return '.vscode/launch.json is tracked by git';
		undo = ensureGitExcluded(folder, info);
		if (!gitSucceeds(folder, ['check-ignore', '-q', LAUNCH_RELATIVE])) {
			if (undo) undo();
			return 'a .gitignore rule keeps .vscode/launch.json visible to git';
		}
	}
	try {
		fs.mkdirSync(path.join(folder, '.vscode'), { recursive: true });
		fs.accessSync(path.join(folder, '.vscode'), fs.constants.W_OK);
	} catch {
		if (undo) undo();
		return '.vscode is not writable';
	}
	return undefined;
}

function upsertByName(list, item) {
	const index = list.findIndex((existing) => existing.name === item.name);
	if (index >= 0) {
		list[index] = item;
	} else {
		list.push(item);
	}
}

function writeLaunch(folder, launch) {
	fs.writeFileSync(launchPath(folder), JSON.stringify(launch, null, '\t') + '\n');
}

function writeGroup(folder, compound, memberConfigs) {
	const launch = readLaunch(folder);
	memberConfigs.forEach((config) => upsertByName(launch.configurations, config));
	upsertByName(launch.compounds, compound);
	writeLaunch(folder, launch);
}

function removeGroup(folder, name) {
	const launch = readLaunch(folder);
	launch.compounds = launch.compounds.filter((compound) => compound.name !== name);
	const stillUsed = new Set(launch.compounds.flatMap((compound) => (Array.isArray(compound.configurations) ? compound.configurations : [])));
	launch.configurations = launch.configurations.filter((config) => !config[CONFIG_MARKER] || stillUsed.has(config.name));
	writeLaunch(folder, launch);
}

module.exports = { readLaunch, prepareLaunchFile, ownershipProblem, writeGroup, removeGroup, stripCommentsAndTrailingCommas };
