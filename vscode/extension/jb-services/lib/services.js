const path = require('path');
const { CONFIG_MARKER, isViteDevScript, certainVitePort, runCommandScript } = require('./configs');

function scriptKey(folder, dir, script) {
	return `${folder.uri.toString()}::script::${dir}::${script}`;
}

function configKey(folder, name) {
	return `${folder ? folder.uri.toString() : ''}::config::${name}`;
}

// A script's shown name can change while it runs, so its key is built from its folder and script instead.
function serviceKey(folder, scripts, name, configuration = {}) {
	const command = configuration[CONFIG_MARKER] && runCommandScript(configuration.command);
	const script = scripts.find((item) => command && item.pkg.dir === configuration.cwd && item.entry.script === command) || scripts.find((item) => item.name === name);
	return script ? script.key : configKey(folder, name);
}

function portsOfActiveApps(scripts, isActive) {
	const ports = scripts
		.filter((script) => isActive(script.key) && isViteDevScript(script.entry))
		.map((script) => certainVitePort(script.pkg, script.entry));
	return [...new Set(ports.filter(Boolean))];
}

function containsAny(deleted, dirs) {
	return dirs.some((dir) => dir === deleted || dir.startsWith(deleted + path.sep));
}

module.exports = { scriptKey, configKey, serviceKey, portsOfActiveApps, containsAny };
