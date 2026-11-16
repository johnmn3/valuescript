// Lane P, Phase 4 L-3b + the snapshot arm of the closing
// measurement: run the route2 "cohost" role in ONE of two arms —
// source boot (boot!) or snapshot boot (boot-from-snapshot!) —
// under the L-3b manifest check. Modeled on Lane A's cohost-run.mjs
// (same shared region memory, same worker.mjs, same snap-dir
// convention); the role is finite either way: boot -> 4 evals ->
// battery -> VALUE/DIGESTS/STATE/DONE.
//
// The manifest check runs BEFORE any instantiation: the carried
// manifest (beside the image) is compared field by field against
// the pinned manifest (env PIN_MANIFEST, a JSON file — in product
// terms the leg entry's pinned hashes). A mismatch refuses BY NAME
// (SNAP-REFUSED <field> carried=.. pinned=..), exit 3, and no
// Worker is ever spawned. SNAP=0|1 selects the role's
// :cohost-snapshot flag; the check applies to both arms (the
// manifest names what THIS image claims, whichever boot it runs).
//   node --experimental-wasm-exnref snaprun.mjs <classes.wasm> <work-dir>
import { Worker } from 'node:worker_threads';
import path from 'node:path';
import fs from 'node:fs';
import crypto from 'node:crypto';

const wasm = path.resolve(process.argv[2]);
const snapDir = path.resolve(process.argv[3] || '/tmp/route2-snap');
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');
const here = process.env.ROUTE2_DIR || '/home/john/p3w/repo/multi-bodied/route2-teavm';
const PAGES = Number(process.env.BODY_PAGES || 20480);
const useSnapshot = process.env.SNAP === '1';

// ---- L-3b: manifest check at load --------------------------------
const carried = JSON.parse(fs.readFileSync(path.join(path.dirname(wasm), 'manifest.json'), 'utf8'));
const pinned = JSON.parse(fs.readFileSync(process.env.PIN_MANIFEST, 'utf8'));
const imageHash = 'sha256:' + crypto.createHash('sha256').update(fs.readFileSync(wasm)).digest('hex');
for (const f of ['stock', 'adapter', 'adapter-source', 'snapshot', 'image']) {
  const c = f === 'image' ? imageHash : carried[f];
  if (c !== pinned[f]) {
    console.log(`SNAP-REFUSED field=${f} carried=${c} pinned=${pinned[f]} — load failure (cohost.sister/load-failed), no instantiation`);
    process.exit(3);
  }
}
console.log('SNAP-MANIFEST OK fields=stock,adapter,adapter-source,snapshot,image');

fs.mkdirSync(snapDir, { recursive: true });
process.chdir(snapDir);
fs.rmSync('mb', { recursive: true, force: true });
const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES, shared: true });
new DataView(memory.buffer).setInt32(0, 0x32564545, true);

const bodyText = `{:dir "mb" :body :a :peer :b :role "cohost" :tag 7${useSnapshot ? ' :cohost-snapshot true' : ''}}`;
const timeoutMs = Number(process.env.COHOST_TIMEOUT_MS || 1200000);

const done = new Promise((resolve, reject) => {
  const w = new Worker(path.join(here, 'worker.mjs'), {
    workerData: { wasm, runtime, memory, snap: snapDir, args: [], here, bodyText },
  });
  const timer = setTimeout(() => {
    console.log('SNAP-RUNNER-TIMEOUT ms=' + timeoutMs);
    w.terminate();
    resolve('timeout');
  }, timeoutMs);
  w.on('message', (m) => { if (m.kind === 'out') console.log(m.text); });
  w.on('error', (e) => { clearTimeout(timer); reject(e); });
  w.on('exit', (code) => { clearTimeout(timer); code === 0 ? resolve('exit-0') : reject(new Error('worker exit ' + code)); });
});
console.log('SNAP-RUNNER-RESULT', await done);
