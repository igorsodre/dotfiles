const fs = require('fs');
const path = require('path');

function runActivity(tick) {
	return tick * 2;
}

fs.writeFileSync(path.join(__dirname, '..', 'env.txt'), String(process.env.TEMPORAL_DEBUG));
let tick = 0;
setInterval(() => {
	tick += 1;
	runActivity(tick);
}, 200);
