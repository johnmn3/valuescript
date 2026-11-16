import fs from 'fs';
const dir = process.argv[2];
try { await WebAssembly.compile(fs.readFileSync(dir + '/classes.wasm')); console.log(dir, 'V8-VALID'); }
catch (e) { console.log(dir, 'V8-INVALID', String(e)); }
