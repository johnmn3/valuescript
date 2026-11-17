// P0 DISCRIMINATOR — Phase-1 replica with host-import tracing on
// body :b. Two role-"time" bodies, one shared Memory, main thread.
// Every eve.region / eve.journal import call of body :b is logged
// (name + running count) to stderr, so a spin's locus is named by
// the last trace line: inside an import, behind a returned import
// (in-body), or before any import (load/entry).
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { bindRegion } from './eve-region-imports.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const require = createRequire(import.meta.url);
require(path.join(here, 'img', 'wasm-gc-runtime.js'));
const say = (s) => fs.writeSync(2, s + '\n');

const work = path.join(here, 'work-min2');
fs.rmSync(work, { recursive: true, force: true });
fs.mkdirSync(work, { recursive: true });
process.chdir(work);

const pages = 24576;
const memory = new WebAssembly.Memory({ initial: pages, maximum: pages, shared: true });
const kmod = await WebAssembly.compile(fs.readFileSync(path.join(here, 'img', 'kernel.wasm')));
const kinst = await WebAssembly.instantiate(kmod, { env: { memory } });
if (kinst.exports.alloc_set_current_thread_id) kinst.exports.alloc_set_current_thread_id(1);
const block = kinst.exports.alloc_block(8);
new Uint8Array(memory.buffer, 0, 4096 + 120 * 128).fill(0);
new DataView(memory.buffer).setInt32(0, 0x32564545, true);
say('MIN2 kernel alloc_block ' + block);

const edn = (role, me, peer) =>
  '{:dir "mb" :body ' + me + ' :peer ' + peer + ' :role "' + role + '" :tag ' +
  (me === ':a' ? '7' : '42') + '}';

async function loadBody(bodyText, trace) {
  const region = bindRegion(memory.buffer, work, memory, bodyText);
  const teavm = await globalThis.TeaVM.wasmGC.load(path.join(here, 'img', 'classes.wasm'), {
    installImports(importObj) {
      region.install(importObj);
      if (trace) {
        for (const grp of ['eve.region', 'eve.journal']) {
          const g = importObj[grp];
          if (!g) continue;
          for (const k of Object.keys(g)) {
            if (typeof g[k] !== 'function') continue;
            const orig = g[k];
            let n = 0;
            g[k] = (...a) => {
              n++;
              if (n <= 40 || n % 1000 === 0) say('TRACE ' + grp + '.' + k + ' #' + n);
              return orig(...a);
            };
          }
        }
      }
    },
  });
  return teavm;
}

say('MIN2 loading body :a');
const a = await loadBody(edn('time', ':a', ':b'), false);
say('MIN2 :a loaded; running main');
await a.exports.main([]);
say('MIN2 :a main returned');
say('MIN2 loading body :b (traced)');
const b = await loadBody(edn('time', ':b', ':a'), true);
say('MIN2 :b loaded; running main');
await b.exports.main([]);
say('MIN2 :b main returned');
say('MIN2 DONE');
