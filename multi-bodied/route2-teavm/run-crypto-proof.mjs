// G5 proof runner: load the crypto proof image with the seat's import
// groups installed (region + process — bindRegion installs eve.region /
// eve.journal / eve.body; bindProcess installs eve.process, the group
// eve.crypto's random-bytes rides through eve.process) and relay its
// CRYPTO lines; the exit code is the CRYPTO-PROOF verdict.
//
//   node run-crypto-proof.mjs <classes.wasm>
import path from 'node:path';
import { createRequire } from 'node:module';
import { freshRegion } from './eve-region-imports.mjs';
import { freshProcess } from './eve-process-imports.mjs';

const wasm = path.resolve(process.argv[2]);
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');
const require = createRequire(import.meta.url);
require(runtime);

const region = freshRegion('/tmp/crypto-proof-snap');
const proc = freshProcess();
const lines = [];
const orig = console.log;
console.log = (...xs) => { const s = xs.join(' '); lines.push(s); orig(s); };
let teavm;
try {
  teavm = await globalThis.TeaVM.wasmGC.load(wasm, {
    installImports(importObj) { region.install(importObj); proc.install(importObj); },
  });
  await teavm.exports.main([]);
} catch (e) {
  orig('CRYPTO-PROOF FAIL load/run: ' + (e && e.stack ? e.stack : e));
  process.exit(1);
}
console.log = orig;
const verdict = lines.find((l) => l.startsWith('CRYPTO-PROOF'));
if (verdict && verdict.includes(' PASS ')) process.exit(0);
orig('CRYPTO-PROOF FAIL no passing verdict line');
process.exit(1);
