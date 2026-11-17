// P0 DISCRIMINATOR 2 — is the second-load spin about sharing, or
// about loading the same TeaVM image twice in one process at all?
// Two loads of the body image, each over its OWN private region
// buffer (createCommon), no kernel, no shared WebAssembly.Memory,
// both role "time", sequential on the main thread.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { bindRegion, freshRegion } from './eve-region-imports.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
require(path.join(here, 'img', 'wasm-gc-runtime.js'));
const say = (s) => fs.writeSync(2, s + '\n');

const work = path.join(here, 'work-min3');
fs.rmSync(work, { recursive: true, force: true });
fs.mkdirSync(work, { recursive: true });
process.chdir(work);

const edn = (me) =>
  '{:dir "mb' + me + '" :body ' + me + ' :peer :b :role "time" :tag 7}';

async function loadAndRun(me) {
  const { createCommon } = await import('./region-table.mjs');
  const sab = createCommon({ totalBytes: 1610612736 });
  const r2 = bindRegion(sab, work, null, edn(me));
  say('MIN3 loading body ' + me);
  const t = Date.now();
  const teavm = await globalThis.TeaVM.wasmGC.load(path.join(here, 'img', 'classes.wasm'), {
    installImports(importObj) { r2.install(importObj); },
  });
  say('MIN3 body ' + me + ' loaded in ' + (Date.now() - t) + ' ms; running main');
  await teavm.exports.main([]);
  say('MIN3 body ' + me + ' main returned');
}

await loadAndRun(':a');
say('MIN3 first body complete');
await loadAndRun(':b');
say('MIN3 DONE');
