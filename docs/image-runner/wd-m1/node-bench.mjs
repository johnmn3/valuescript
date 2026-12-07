import fs from 'node:fs'; import { setup, N_SUM } from './setup.mjs';
const t0 = performance.now(); const inst = {};
for (const m of ['aot', 'reg', 'clo']) inst[m] = new WebAssembly.Instance(new WebAssembly.Module(fs.readFileSync(m + '.wasm')));
const B = setup(inst); const tSetup = performance.now() - t0;
const FIBCALLS = 2692537; // fib(30) calls: 2*fib(31)-1
for (const k of ['aot', 'reg', 'clo']) {
  const b = B[k]; const fr = [], sr = [];
  for (let r = 0; r < 5; r++) { let s = performance.now(); const f = b.fib(30); fr.push(performance.now() - s); if (f !== 832040) throw k + ' fib ' + f;
    s = performance.now(); const v = b.sum(N_SUM); sr.push(performance.now() - s); if (v !== 536346624) throw k + ' sum ' + v; }
  fr.sort((a, b) => a - b); sr.sort((a, b) => a - b);
  console.log(`M1-NODE ${k}: fib(30) ${fr[2].toFixed(1)} ms = ${(fr[2] * 1e6 / FIBCALLS).toFixed(2)} ns/call · sum(2^20) ${sr[2].toFixed(2)} ms = ${(sr[2] * 1e6 / N_SUM).toFixed(2)} ns/el · size ${fs.statSync(k + '.wasm').size} B`);
}
console.log(`M1-NODE setup ${tSetup.toFixed(1)} ms · rss ${(process.memoryUsage().rss / 2 ** 20).toFixed(0)} MB`);
