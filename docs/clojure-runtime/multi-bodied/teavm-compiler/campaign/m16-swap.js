// M16 swap probe (X4 recreation from research 03 §4.3 description):
// hot loop through a mutable funcref slot (call_ref) and through a table
// (call_indirect); swap the target after warm-up; time before/after.
// Usage: node swap.js base.wasm opt.wasm
const fs = require('fs');
async function main() {
  const baseBytes = fs.readFileSync(process.argv[2]);
  const optBytes = fs.readFileSync(process.argv[3]);
  const tCompile0 = performance.now();
  const base = await WebAssembly.instantiate(baseBytes, {});
  const tInst = performance.now() - tCompile0;
  const N = 10000000;
  const timeit = (f) => { const t = performance.now(); const v = f(); return [performance.now() - t, v]; };
  // warm-up + before
  base.instance.exports.loop(1000000);
  const [refBefore] = timeit(() => base.instance.exports.loop(N));
  const [indBefore] = timeit(() => base.instance.exports.loop_indirect(N));
  // install late module (cross-instance slot write)
  const t0 = performance.now();
  const opt = await WebAssembly.instantiate(optBytes, { base: base.instance.exports });
  opt.instance.exports.install();
  base.instance.exports.swap_indirect();
  const tInstall = performance.now() - t0;
  const [refAfter] = timeit(() => base.instance.exports.loop(N));
  const [indAfter] = timeit(() => base.instance.exports.loop_indirect(N));
  console.log(`SWAP instantiate-ms=${tInst.toFixed(2)} install-ms=${tInstall.toFixed(3)} call_ref before=${refBefore.toFixed(2)} after=${refAfter.toFixed(2)} ratio=${(refAfter / refBefore).toFixed(2)} call_indirect before=${indBefore.toFixed(2)} after=${indAfter.toFixed(2)} ratio=${(indAfter / indBefore).toFixed(2)}`);
}
main().catch(e => { console.error('FAIL', e); process.exit(1); });
