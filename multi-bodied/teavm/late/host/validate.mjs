// Compile-only validation of late objects against a base image (no instantiation):
//   node validate.mjs <base.wasm> idx            -> prints "<objIdx> <thrIdx>" for Coverage -Dcov.objIdx/-Dcov.thrIdx
//   node validate.mjs <base.wasm> <blob-dir>     -> VALIDATE n= ok= bad= (+ first errors)
import fs from 'node:fs';
import path from 'node:path';
import { lateHost } from './late-host.mjs';
const [wasm, dir] = process.argv.slice(2);
const late = lateHost(wasm);
if (dir === 'idx') { console.log(late.contractIdx().join(' ')); process.exit(0); }
let ok = 0, bad = 0; const errs = new Map();
for (const f of fs.readdirSync(dir).filter((x) => x.endsWith('.blob'))) {
  const e = late.validate(new Uint8Array(fs.readFileSync(path.join(dir, f))));
  if (e === null) ok++; else { bad++; const k = e.replace(/\d+/g, 'N').slice(0, 140); if (!errs.has(k)) errs.set(k, [0, f]); errs.get(k)[0]++; }
}
console.log(`VALIDATE n=${ok + bad} ok=${ok} bad=${bad}`);
for (const [k, [n, f]] of [...errs].sort((a, b) => b[1][0] - a[1][0]).slice(0, 15)) console.log(`${String(n).padStart(6)}  ${k}   e.g. ${f}`);
