import fs from 'node:fs';

const file = process.argv[2];
if (!fs.existsSync(file)) {
	console.log(`FAIL no results were written (${file})`);
	process.exit(1);
}
const results = JSON.parse(fs.readFileSync(file, 'utf8'));
let failed = 0;
for (const result of results) {
	if (result.ok) {
		console.log(`ok   ${result.name}`);
	} else {
		failed += 1;
		console.log(`FAIL ${result.name}${result.detail ? `: ${result.detail}` : ''}`);
	}
}
const finished = results.some((result) => result.name === 'suite finished without an exception' && result.ok);
if (!finished) {
	console.log('FAIL the suite did not finish');
	process.exit(1);
}
process.exit(failed ? 1 : 0);
