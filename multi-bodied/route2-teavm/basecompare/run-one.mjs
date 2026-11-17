// BASE bucket base-compare: run ONE route2 worker (worker.mjs) over a
// fresh shared region memory and print its output. Used for the
// Node side of steps B and C, whose mains are not route2.body and
// need no /body.edn (pass an empty body text).
//
//   node run-one.mjs <classes.wasm> <work-dir> [args...]
//
// Exit 0 when the worker prints a line containing DONE or a JPROBE
// BAD= line; 1 on worker failure; 3 on the 180 s timeout.
import { Worker } from 'node:worker_threads';
import path from 'node:path';
import fs from 'node:fs';

const wasm = path.resolve(process.argv[2]);
const work = path.resolve(process.argv[3]);
const args = process.argv.slice(4);
fs.mkdirSync(work, { recursive: true });
process.chdir(work);

// Region sizing (BASE-17): 20480 pages -> 79 region slots; one creator
// domain needs 38 (BASE-16 section 1). Same default as host.mjs.
const PAGES = Number(process.env.BODY_PAGES || 20480);
const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES, shared: true });
new DataView(memory.buffer).setInt32(0, 0x32564545, true);
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');
const here = path.dirname(new URL(import.meta.url).pathname);

const done = new Promise((resolve) => {
  const w = new Worker(path.join(here, '..', 'worker.mjs'), {
    workerData: { wasm, runtime, memory, snap: work, args, here, bodyText: '' },
  });
  const timer = setTimeout(() => { console.log('BASE-COMPARE-TIMEOUT'); w.terminate(); resolve(3); }, 180000);
  let settled = false;
  const finish = (rc) => {
    if (settled) return;
    settled = true;
    clearTimeout(timer);
    w.terminate();
    resolve(rc);
  };
  w.on('message', (m) => {
    if (m.kind === 'out') {
      console.log(m.text);
      if (m.text.includes('DONE') || m.text.includes('JPROBE BAD=')) finish(0);
      if (m.text.includes('FAIL')) finish(1);
    }
  });
  w.on('error', (e) => { console.log('BASE-COMPARE-WORKER-ERROR ' + (e && e.message)); finish(1); });
  w.on('exit', (code) => finish(code === 0 ? 0 : 1));
});
process.exit(await done);
