const fs = require('fs');
const path = require('path');

function handleRequest(count) {
	const reply = `request ${count}`;
	return reply;
}

let count = 0;
fs.writeFileSync(path.join(__dirname, '..', 'started.txt'), String(process.pid));
setInterval(() => {
	count += 1;
	handleRequest(count);
}, 200);
