const { runCommandScript } = require('./configs');

function scriptOfSavedConfig(entry, name) {
	const saved = entry.ownConfigurations.find((config) => config.name === name);
	if (!saved) return undefined;
	const script = runCommandScript(saved.command);
	return entry.scripts.find((item) => item.pkg.dir === saved.cwd && item.entry.script === script);
}

function scriptOfOtherSpelling(entry, name) {
	const withFolder = entry.scripts.find((item) => `${item.pkg.packageName} (${item.pkg.relativeDir}) › ${item.entry.script}` === name);
	if (withFolder) return withFolder;
	const plain = entry.scripts.filter((item) => `${item.pkg.packageName} › ${item.entry.script}` === name);
	return plain.length === 1 ? plain[0] : undefined;
}

// A script's name changes when another package gets or loses the same package name, so the saved folder and script come first.
function currentName(entry, name) {
	const saved = scriptOfSavedConfig(entry, name);
	if (saved) return saved.name;
	if ([...entry.scripts, ...entry.configs].some((item) => item.name === name)) return name;
	const script = scriptOfOtherSpelling(entry, name);
	return script ? script.name : name;
}

// Like VS Code: the only workspace folder with that configuration, or the compound's own folder when several have it.
function folderOfPlainMember(entries, entry, name) {
	const holders = entries.filter((other) => other.launchNames.includes(name));
	return holders.length === 1 ? holders[0].folder : entry.folder;
}

// A member is a name, or { name, folder } where folder is the name of a workspace folder.
function resolveMember(entries, entry, member, ownGroup) {
	if (typeof member === 'string') {
		return ownGroup ? { name: currentName(entry, member), folder: entry.folder } : { name: member, folder: folderOfPlainMember(entries, entry, member) };
	}
	if (!member || typeof member.name !== 'string') return undefined;
	const named = entries.find((other) => other.folder.name === member.folder);
	return { name: member.name, folder: (named || entry).folder };
}

module.exports = { resolveMember };
