// Tracks which services run and which are asked to start. start(target, noDebug) and stop(session) are the debugger's own calls.
// A request belongs to one start or restart: it is 'waiting' for its turn, then 'starting', and is gone when that start ends.
function createLifecycle({ start, stop, onChange, stopTimeoutMs }) {
	const running = new Map();
	const requests = new Map();
	const endListeners = new Map();

	function isRunning(key) {
		return running.has(key);
	}

	function isStarting(key) {
		return !running.has(key) && requests.has(key) && requests.get(key).phase === 'starting';
	}

	function isBusy(key) {
		return isRunning(key) || isStarting(key);
	}

	function isActive(key) {
		return running.has(key) || requests.has(key);
	}

	function addRequests(refs, phase) {
		return refs.map((ref) => {
			const request = { ref, phase, cancelled: false };
			requests.set(ref.key, request);
			return request;
		});
	}

	function isCurrent(request) {
		return requests.get(request.ref.key) === request;
	}

	function removeRequests(list) {
		list.filter(isCurrent).forEach((request) => requests.delete(request.ref.key));
	}

	async function startTogether(refs, target, noDebug) {
		const started = addRequests(refs, 'starting');
		onChange();
		try {
			return (await start(target, noDebug)) || started.some((request) => request.cancelled);
		} catch (error) {
			if (started.some((request) => request.cancelled)) return true;
			throw error;
		} finally {
			removeRequests(started);
			onChange();
		}
	}

	async function startWaiting(waiting, targetOf, noDebugOf) {
		let allStarted = true;
		const errors = [];
		for (const request of waiting) {
			const { ref } = request;
			if (!isCurrent(request) || isRunning(ref.key)) continue;
			try {
				allStarted = (await startTogether([ref], targetOf(ref), noDebugOf(ref))) && allStarted;
			} catch (error) {
				errors.push(error.message);
			}
		}
		removeRequests(waiting);
		if (errors.length) throw new Error(errors.join(' '));
		return allStarted;
	}

	function startEach(refs, targetOf, noDebugOf) {
		return startWaiting(addRequests(refs, 'waiting'), targetOf, noDebugOf);
	}

	// Lets starts go on that were cancelled but have not ended yet; returns whether there were any.
	function resume(keys) {
		const cancelled = keys.filter(isStarting).map((key) => requests.get(key)).filter((request) => request.cancelled);
		cancelled.forEach((request) => (request.cancelled = false));
		return cancelled.length > 0;
	}

	function cancel(keys = [...requests.keys()]) {
		for (const key of keys) {
			const request = requests.get(key);
			if (request && request.phase === 'starting') request.cancelled = true;
			else requests.delete(key);
		}
	}

	function stopSession(session) {
		return new Promise((resolve) => {
			const timer = setTimeout(finish, stopTimeoutMs);
			function finish() {
				clearTimeout(timer);
				endListeners.delete(finish);
				resolve();
			}
			endListeners.set(finish, session.id);
			stop(session);
		});
	}

	async function stopRunning(keys) {
		await Promise.all(keys.filter(isRunning).map((key) => stopSession(running.get(key).session)));
	}

	function stopServices(keys) {
		cancel(keys);
		return stopRunning(keys);
	}

	// Returns the refs that did not stop in time, or whether the others started again.
	async function restart(refs, targetOf) {
		const modes = new Map(refs.map((ref) => [ref, noDebugOf(ref.key)]));
		const waiting = addRequests(refs, 'waiting');
		await stopRunning(refs.map((ref) => ref.key));
		const stuck = refs.filter((ref) => isRunning(ref.key));
		if (stuck.length) {
			removeRequests(waiting);
			return { stuck, started: false };
		}
		return { stuck, started: await startWaiting(waiting, targetOf, (ref) => modes.get(ref)) };
	}

	function sessionStarted(key, session, noDebug) {
		running.set(key, { session, noDebug });
		onChange();
		const request = requests.get(key);
		if (request && request.cancelled) stopSession(session);
	}

	function sessionEnded(session) {
		const [key] = [...running].find(([, entry]) => entry.session.id === session.id) || [];
		if (key !== undefined) {
			running.delete(key);
			// A compound's start ends only when its slowest member is up, so an ended member must not wait for that.
			if (requests.has(key) && requests.get(key).phase === 'starting') requests.delete(key);
			onChange();
		}
		[...endListeners].filter(([, id]) => id === session.id).forEach(([finish]) => finish());
	}

	function sessionOf(key) {
		return running.has(key) ? running.get(key).session : undefined;
	}

	function noDebugOf(key) {
		return running.has(key) && running.get(key).noDebug;
	}

	function startingRefs() {
		return [...requests.values()].filter((request) => request.phase === 'starting').map((request) => request.ref);
	}

	return { isRunning, isStarting, isBusy, isActive, startTogether, startEach, resume, cancel, stopServices, restart, sessionStarted, sessionEnded, sessionOf, noDebugOf, startingRefs };
}

module.exports = { createLifecycle };
