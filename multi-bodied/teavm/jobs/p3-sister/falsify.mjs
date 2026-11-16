// Phase 3 SIS-1 falsifier driver (process binding): the sister
// service host (role sister-serve, :a) and the falsifier client
// (role peer-falsify, :b) as two Workers over one shared region —
// host.mjs's spawn/choreography shape, unchanged. The client fires
// the SIS-1/SIS-2 shots as :var calls to
// cohost.teavm-sister/invoke-member; the driver prints every body
// line, then the EVJ1 journal check and the VALUE/DIGESTS
// equality lines. Per-arm expectations (narrow vs widened
// supplier) are judged from the FALSIFY-* lines by the lane.
//
//   node --experimental-wasm-exnref falsify.mjs <wasm> <work-dir>
import { Worker } from 'node:worker_threads';
import path from 'node:path';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const wasm = path.resolve(process.argv[2]);
const work = path.resolve(process.argv[3]);
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');
const PAGES = Number(process.env.BODY_PAGES || 20480);
const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES, shared: true });
new DataView(memory.buffer).setInt32(0, 0x32564545, true);

function spawn(bodyText) {
  let out = '';
  let ready;
  const readyP = new Promise((r) => { ready = r; });
  const done = new Promise((resolve, reject) => {
    const w = new Worker(new URL('./worker.mjs', import.meta.url), {
      workerData: { wasm, runtime, memory, snap: work, args: [], here, bodyText },
    });
    let settled = false;
    const finish = (err) => {
      if (settled) return;
      settled = true;
      ready();
      w.terminate();
      if (err) reject(err); else resolve(out);
    };
    w.on('message', (m) => {
      if (m.kind === 'out') {
        out += m.text + '\n';
        console.log(m.text);
        if (m.text.includes('READY')) ready();
        if (/(^| )DONE$/.test(m.text)) finish();
      }
    });
    w.on('error', (e) => finish(e));
    w.on('exit', (code) => finish(code === 0 || settled ? null : new Error('worker exit ' + code + '\n' + out)));
  });
  return { done, ready: readyP, out: () => out };
}

function edn(role, me, peer, extra) {
  return '{:dir "mb" :body ' + me + ' :peer ' + peer + ' :role "' + role + '" :tag ' +
    (me === ':a' ? '7' : '42') + (extra ? ' ' + extra : '') + '}';
}

fs.mkdirSync(work, { recursive: true });
process.chdir(work);
fs.rmSync('mb', { recursive: true, force: true });
// peer-falsify's request count depends on the arm: every arm
// completes under the widened supplier (20 requests); under the
// narrow supplier the java.util arms abort at their first call
// (13). EXPECT is the driver's half of that contract.
const EXPECT = process.env.EXPECT || '20';
const serve = spawn(edn('sister-serve', ':a', ':b', ':expect ' + EXPECT));
await serve.ready;
const peer = spawn(edn('peer-falsify', ':b', ':a'));
const [so, po] = await Promise.all([serve.done, peer.done]);

const served = (so.match(/SERVED=\s*(\d+)/) || [])[1];
console.log('FALSIFY-SERVED', served === EXPECT ? 'PASS' : 'FAIL', 'SERVED=' + served, 'EXPECT=' + EXPECT);
const sv = (so.match(/VALUE=\s*(.*)/) || [])[1];
const pv = (po.match(/VALUE=\s*(.*)/) || [])[1];
console.log('FALSIFY-VALUES', sv && sv === pv ? 'EQUAL' : 'FAIL', sv, '|', pv);
const sd = (so.match(/DIGESTS=\s*(.*)/) || [])[1];
const pd = (po.match(/DIGESTS=\s*(.*)/) || [])[1];
console.log('FALSIFY-DIGESTS', sd && sd === pd ? 'EQUAL' : 'FAIL');

const journals = [];
const walk = (d) => {
  for (const n of fs.readdirSync(d)) {
    const p = path.join(d, n);
    if (fs.statSync(p).isDirectory()) walk(p);
    else if (n.endsWith('.journal')) journals.push(p);
  }
};
if (fs.existsSync('mb')) walk('mb');
let evj1 = 0;
for (const p of journals) {
  const b = fs.readFileSync(p);
  if (b.length >= 4 && b[0] === 0x45 && b[1] === 0x56 && b[2] === 0x4a && b[3] === 0x31) evj1++;
}
console.log('EVJ1', evj1 > 0 ? 'ENGAGED' : 'ABSENT', 'files=' + journals.length, 'magic=' + evj1);
process.exit(0);
