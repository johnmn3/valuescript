// Minimal repro: sister boot on the Node MAIN thread, stock glue
// (worker.mjs's installImports shape, default teavmAsync), one main()
// call, settle watch. Usage:
//   node --experimental-wasm-exnref min-repro.mjs <wasm> <workdir> [role]
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { bindRegion } from './eve-region-imports.mjs';
import { bindProcess } from './eve-process-imports.mjs';

const require = createRequire(import.meta.url);
const wasm = path.resolve(process.argv[2]);
const dir = path.resolve(process.argv[3]);
const role = process.argv[4] || 'sister';
fs.mkdirSync(dir, { recursive: true });
process.chdir(dir);
require(path.join(path.dirname(wasm), 'wasm-gc-runtime.js'));
const memory = new WebAssembly.Memory({ initial: 20480, maximum: 20480, shared: true });
new DataView(memory.buffer).setInt32(0, 0x32564545, true);
const bodyText = '{:dir "mb" :body :a :peer :b :role "' + role + '" :tag 7 :expect 30}';
const region = bindRegion(memory.buffer, dir, memory, bodyText);
const proc = bindProcess();
console.log('loading...');
let offers = 0;
let kills = 0;
const teavm = await globalThis.TeaVM.wasmGC.load(wasm, {
  installImports(importObj) {
    region.install(importObj); proc.install(importObj);
    const inner = importObj.teavmAsync;
    importObj.teavmAsync = {
      offer(instance, fn, time) {
        offers++;
        if (offers <= 5 || offers % 100000 === 0) {
          console.log('OFFER #' + offers, 'dt=' + (time - Date.now()));
        }
        return inner.offer(instance, fn, time);
      },
      kill(id) { kills++; return inner.kill(id); },
    };
  },
});
setInterval(() => { console.log('RATE offers=' + offers, 'kills=' + kills); }, 5000);
console.log('loaded; calling main #1');
let settled = false;
const p = teavm.exports.main([]);
Promise.resolve(p).then(() => { settled = true; console.log('MAIN1 SETTLED ok'); },
  (e) => { settled = true; console.log('MAIN1 SETTLED err', e && e.stack ? String(e.stack).split('\n')[0] : e); });
setTimeout(() => { console.log('WATCH 20s settled=' + settled); }, 20000);
setTimeout(() => {
  console.log('WATCH 40s settled=' + settled);
  if (settled) {
    console.log('calling main #2');
    let s2 = false;
    Promise.resolve(teavm.exports.main([])).then(() => { s2 = true; console.log('MAIN2 SETTLED ok'); },
      (e) => { s2 = true; console.log('MAIN2 SETTLED err', e && e.stack ? String(e.stack).split('\n')[0] : e); });
    setTimeout(() => { console.log('WATCH 70s main2 settled=' + s2); process.exit(0); }, 30000);
  } else {
    process.exit(0);
  }
}, 40000);
