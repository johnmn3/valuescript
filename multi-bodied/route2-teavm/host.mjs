// Route 2 exchange harness with TeaVM bodies. No JavaBox, no
// javabox-direct, no /dev/evemem. Two worker threads share one
// Route 2 buffer and run the same wasm-gc image.
//
//   node host.mjs <wasm> <snap-dir>
//
// Prints CONTENTION and SNAPSHOT lines.
//   node host.mjs --exchange <wasm> <work-dir>
// runs route2.body: the 8/8 call, contention 600/600, snapshot-join,
// and checks the domain journal starts with the EVJ1 magic.
import { Worker } from 'node:worker_threads';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { table } from './region-table.mjs';

// Region sizing (BASE-17): one creator domain opens 38 windows and every
// window costs 1 slot of SLOT_BYTES (16 MiB) at the base-compare seats'
// reserveFor () => 0, so the old 1024-page default gave TOTAL_SLOTS=3 and
// C1/D1 died at the 4th window (BASE-16 section 1). 20480 pages =
// 1280 MiB -> dataBase 16 MiB -> 79 slots: two creator domains (76) +
// 3 spare. The BODY_PAGES env override still wins.
const PAGES = Number(process.env.BODY_PAGES || 20480);
async function regionMemory() {
  if (process.env.ROUTE1 === '1') {
    const pages = Number(process.env.BODY_PAGES || 24576);
    const memory = new WebAssembly.Memory({ initial: pages, maximum: pages, shared: true });
    const kernel = process.env.VS_KERNEL || path.resolve(here, '../../vs/src/vs/kernel/wasm/kernel.wasm');
    const kmod = await WebAssembly.compile(fs.readFileSync(kernel));
    const kinst = await WebAssembly.instantiate(kmod, { env: { memory } });
    if (kinst.exports.alloc_set_current_thread_id) kinst.exports.alloc_set_current_thread_id(1);
    const block = kinst.exports.alloc_block(8);
    console.log('ROUTE1 alloc_block', block, 'bytes', memory.buffer.byteLength);
    // The directory lives in the first page. The block alloc_block
    // returned is past it. Zero the directory, then the magic.
    new Uint8Array(memory.buffer, 0, 4096 + 120 * 128).fill(0);
    new DataView(memory.buffer).setInt32(0, 0x32564545, true);
    return memory;
  }
  const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES, shared: true });
  new DataView(memory.buffer).setInt32(0, 0x32564545, true);
  return memory;
}

import fs from 'node:fs';

const here = path.dirname(fileURLToPath(import.meta.url));
const exchange = process.argv[2] === '--exchange';
const wasm = path.resolve(exchange ? process.argv[3] : process.argv[2]);
const snap = path.resolve(exchange ? (process.argv[4] || '/tmp/route2-body') : (process.argv[3] || '/tmp/route2-teavm-snap'));
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');

function run(memory, args, bodyText) {
  return new Promise((resolve, reject) => {
    const w = new Worker(new URL('./worker.mjs', import.meta.url), {
      workerData: { wasm, runtime, memory, snap, args, here, bodyText },
    });
    let out = '';
    w.on('message', (m) => { if (m.kind === 'out') { out += m.text + '\n'; console.log(m.text); } });
    w.on('error', reject);
    w.on('exit', (code) => code === 0 ? resolve(out) : reject(new Error('worker exit ' + code)));
  });
}

function edn(role, me, peer) {
  return '{:dir "mb" :body ' + me + ' :peer ' + peer + ' :role "' + role + '" :tag ' +
    (me === ':a' ? '7' : '42') + '}';
}

function spawn(memory, bodyText) {
  let out = '';
  let ready;
  const readyP = new Promise((r) => { ready = r; });
  const done = new Promise((resolve, reject) => {
    const w = new Worker(new URL('./worker.mjs', import.meta.url), {
      workerData: { wasm, runtime, memory, snap, args: [], here, bodyText },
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

if (process.env.G14 === '1') {
  process.chdir(snap);
  fs.rmSync('mb', { recursive: true, force: true });
  const memory = await regionMemory();
  const a = spawn(memory, edn('g14-a', ':a', ':b'));
  await a.ready;
  const b = spawn(memory, edn('g14-b', ':b', ':a'));
  const [, bo] = await Promise.all([a.done, b.done]);
  const line = (bo.match(/G14 (\{.*\})/) || [])[1];
  const want = '{:fn 42, :proto :from-string, :mm :from-a, :type 42, :epoch 1}';
  const same = line && [':fn 42', ':proto :from-string', ':mm :from-a', ':type 42', ':epoch 1']
    .every((part) => line.includes(part));
  console.log('G14', same ? 'PASS' : 'FAIL', line, 'jvm', want);
  if (!same) process.exit(1);
  process.exit(0);
}

if (exchange) {
  process.chdir(snap);
  fs.rmSync('mb', { recursive: true, force: true });
  const memory = await regionMemory();
  const serve = spawn(memory, edn('serve', ':a', ':b'));
  await serve.ready;
  const call = spawn(memory, edn('call', ':b', ':a'));
  const [so, co] = await Promise.all([serve.done, call.done]);
  const call1 = (co.match(/CALL1=\s*(\S+)/) || [])[1];
  const served = (so.match(/SERVED=\s*(\d+)/) || [])[1];
  const call2 = (co.match(/CALL2=\s*(\{.*\})/) || [])[1];
  console.log('EXCHANGE-8', call1 === '42' && served === '2' ? 'PASS' : 'FAIL', 'CALL1=' + call1, 'CALL2=' + call2, 'SERVED=' + served);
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
  fs.rmSync('mb', { recursive: true, force: true });
  const cmem = await regionMemory();
  const first = spawn(cmem, edn('contend-first', ':a', ':b'));
  await first.ready;
  const second = spawn(cmem, edn('contend-second', ':b', ':a'));
  const [fo, so2] = await Promise.all([first.done, second.done]);
  const cn = Number(((fo + so2).match(/N=\s*(\d+)/) || [])[1]);
  console.log('CONTENTION', cn === 600 ? 'PASS' : 'FAIL', 'N=' + cn, 'of 600');
  const reserveFor = () => 0;
  const tbl = table(cmem.buffer, { reserveFor });
  tbl.force(snap);
  const joined = await regionMemory();
  table(joined.buffer, { reserveFor }).load(snap);
  const join = await spawn(joined, edn('read', ':a', ':b')).done;
  const jn = Number((join.match(/:n\s+(\d+)/) || [])[1]);
  console.log('SNAPSHOT-JOIN', jn === 600 ? 'PASS' : 'FAIL', 'N=' + jn);
  if (call1 !== '42' || served !== '2' || evj1 === 0 || cn !== 600 || jn !== 600) process.exit(1);
  process.exit(0);
}

const memory = await regionMemory();
await run(memory, ['contend', '300']);
await run(memory, ['contend', '300']);
const read = await run(memory, ['read']);
const n = Number((read.match(/^N=(\d+)/m) || [])[1]);
console.log('CONTENTION', n === 600 ? 'PASS' : 'FAIL', 'N=' + n, 'of 600');
await run(memory, ['force']);
const joined = await regionMemory();
table(joined.buffer).load(snap);
// ProbeMain routes only contend / read / force; "join" printed PROBE
// UNKNOWN and the N= parse below read NaN without the join ever running
// (BASE-16 section 2). Ask for "read", as the read phase above does.
const join = await run(joined, ['read']);
const jn = Number((join.match(/^N=(\d+)/m) || [])[1]);
console.log('SNAPSHOT-JOIN', jn === 600 ? 'PASS' : 'FAIL', 'N=' + jn);
console.log('EVJ1 not engaged, pending ruling');
if (n !== 600 || jn !== 600) process.exit(1);
