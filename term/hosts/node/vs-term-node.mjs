#!/usr/bin/env -S node --no-warnings
// vs-term-node — the Node host of the VS terminal layer: raw mode + byte pump, nothing else (vs/term/ARCHITECTURE.md).
//   vs/term/hosts/node/vs-term-node.mjs <program.wasm>
// The guest is the unchanged linked program, run by worker.mjs; this thread owns the terminal: raw mode when stdin
// and stdout are TTYs (libuv's raw mode keeps ONLCR — the contract), the bytes into a SharedArrayBuffer ring, a
// resize as ESC [ 8 ; rows ; cols t and a SIGINT as 0x03 in-band, the terminal restored on exit.
// JavaScript by necessity (Node runs only JS and wasm): the exception is recorded in vs/term/SCOPE-DECISIONS.md.
import { Worker } from 'node:worker_threads';
const prog = process.argv[2];
if (!prog) { process.stderr.write('usage: vs-term-node.mjs <program.wasm>\n'); process.exit(2); }
const SIZE = 1 << 16;
const sab = new SharedArrayBuffer(16 + SIZE);           // ctl: [0] bytes written, [1] bytes read, [2] input closed
const ctl = new Int32Array(sab, 0, 4), data = new Uint8Array(sab, 16);
const raw = !!(process.stdin.isTTY && process.stdout.isTTY);
const env = raw ? { VS_TERM: 'raw', COLUMNS: String(process.stdout.columns), LINES: String(process.stdout.rows) } : {};
const tty0 = !!process.stdin.isTTY;
const w = new Worker(new URL('./worker.mjs', import.meta.url),
  { workerData: { prog, sab, env, tty0 }, resourceLimits: { stackSizeMb: 64 } });
function push(bytes) {
  let wi = Atomics.load(ctl, 0);
  for (const b of bytes) { data[wi % SIZE] = b; wi = (wi + 1) | 0; }
  Atomics.store(ctl, 0, wi); Atomics.notify(ctl, 0);
}
// the key-boundary rule (vs/term/ARCHITECTURE.md): an event waits while the forwarded bytes end inside an escape
// sequence (a lone ESC releases it after 100 ms) or a bracketed paste (never split, however slow) — vs-term's Pump
let tail = '', inPaste = false, held = [];
const openSeq = (t) => { const j = t.lastIndexOf('\x1b'); if (j < 0) return false; const r = t.slice(j + 1);
  return r === '' || r === 'O' || (r[0] === '[' && /^[\x20-\x3f]*$/.test(r.slice(1))); };
const release = (force) => { if (held.length && !inPaste && (force || !openSeq(tail))) { held.forEach(push); held = []; tail = ''; } };
const event = (bytes) => { held.push(bytes); release(false); if (held.length) setTimeout(() => release(true), 100); };
if (raw) process.stdin.setRawMode(true);
process.stdin.on('data', (d) => {
  push(d);
  tail = (tail + d.toString('latin1')).slice(-32);
  const a = tail.lastIndexOf('\x1b[200~'), b = tail.lastIndexOf('\x1b[201~');
  if (a >= 0 || b >= 0) inPaste = a > b;
  release(false);
});
process.stdin.on('end', () => { Atomics.store(ctl, 2, 1); Atomics.notify(ctl, 0); });
if (raw) process.stdout.on('resize', () => event(Buffer.from(`\x1b[8;${process.stdout.rows};${process.stdout.columns}t`)));
process.on('SIGINT', () => event([3]));
const restore = () => { if (raw) { try { process.stdin.setRawMode(false); process.stdout.write('\x1b[?2004l'); } catch {} } };
process.on('SIGTERM', () => { restore(); process.exit(143); });
w.on('error', (e) => { restore(); console.error('vs-term-node:', e); process.exit(70); });
w.on('exit', (code) => { restore(); process.exit(code); });
