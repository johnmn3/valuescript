// The guest's thread of vs-term-node.mjs: the unchanged program under node:wasi (preview1), except the three calls
// that read the terminal — fd_read(0), fd_filestat_get(0), poll_oneoff on fd 0 — which are served from the ring.
import { workerData, parentPort } from 'node:worker_threads';
import { WASI } from 'node:wasi';
import fs from 'node:fs';
const { prog, sab, env, tty0, bridge } = workerData;
const ctl = new Int32Array(sab, 0, 4), data = new Uint8Array(sab, 16), SIZE = data.length;
const wasi = new WASI({ version: 'preview1', args: [prog], env, preopens: { '/': process.cwd() }, returnOnExit: true });
const imports = wasi.getImportObject(), p1 = imports.wasi_snapshot_preview1;
let mem;
const dv = () => new DataView(mem.buffer);
const avail = () => (Atomics.load(ctl, 0) - Atomics.load(ctl, 1)) | 0;
const closed = () => Atomics.load(ctl, 2) === 1;
// Wait for input. The write index ctl[0] is the sequence word: it is read ONCE, emptiness is judged against that value,
// and the wait is on that same value — a producer's write (data first, then the index, then the notify) between the
// check and the wait changes the word, so the wait returns at once. (Re-reading the word after the check lost that wake-up.)
const waitInput = (ms) => { const s = Atomics.load(ctl, 0); if (((s - Atomics.load(ctl, 1)) | 0) === 0 && !closed()) Atomics.wait(ctl, 0, s, ms); };
const read = p1.fd_read, fstat = p1.fd_filestat_get, poll = p1.poll_oneoff, write = p1.fd_write;
if (bridge) {   // vs-serve-node.mjs: the program's stdout belongs to the bridge (frames and passthrough), cut on the main thread
  p1.fd_write = (fd, iovs, n, nwritten) => {
    if (fd !== 1) return write(fd, iovs, n, nwritten);
    const v = dv(), u8 = new Uint8Array(mem.buffer); const parts = []; let got = 0;
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
      parts.push(u8.slice(p, p + len)); got += len; }
    parentPort.postMessage(Buffer.concat(parts)); v.setUint32(nwritten, got, true); return 0;
  };
}
p1.fd_read = (fd, iovs, n, nread) => {
  if (fd !== 0) return read(fd, iovs, n, nread);
  while (avail() === 0 && !closed()) waitInput(Infinity);
  const v = dv(), u8 = new Uint8Array(mem.buffer); let got = 0, ri = Atomics.load(ctl, 1);
  for (let i = 0; i < n; i++) {
    const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
    // what the ring holds, up to len, in one or two copies around its wrap, the read index stored once (a body's bytes
    // were a store a byte)
    const k = Math.min(len, avail()), at = ((ri % SIZE) + SIZE) % SIZE, first = Math.min(k, SIZE - at);
    u8.set(data.subarray(at, at + first), p); if (k > first) u8.set(data.subarray(0, k - first), p + first);
    ri = (ri + k) | 0; Atomics.store(ctl, 1, ri); got += k;
  }
  v.setUint32(nread, got, true); return 0;
};
p1.fd_filestat_get = (fd, buf) => {   // fd 0 is the ring: filetype 0 under the byte pump, 2 for a cooked terminal
  if (fd !== 0) return fstat(fd, buf);
  new Uint8Array(mem.buffer, buf, 64).fill(0); dv().setUint8(buf + 16, tty0 && !env.VS_TERM ? 2 : 0); return 0;
};
p1.poll_oneoff = (subs, events, n, nevents) => {
  const v = dv(); let fdSub = -1, clockNs = null;
  for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
    if (tag === 1 && v.getUint32(s + 16, true) === 0) fdSub = i;
    else if (tag === 0) { const t = Number(v.getBigUint64(s + 24, true)); clockNs = clockNs === null ? t : Math.min(clockNs, t); } }
  if (fdSub < 0) return poll(subs, events, n, nevents);
  if (clockNs !== null) waitInput(clockNs / 1e6);
  const ready = avail() > 0 || closed(); let k = 0;
  for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
    if ((tag === 1 && i === fdSub && ready) || (tag === 0 && !ready)) { const e = events + 32 * k++;
      new Uint8Array(mem.buffer, e, 32).fill(0); v.setBigUint64(e, v.getBigUint64(s, true), true); v.setUint8(e + 10, tag); } }
  v.setUint32(nevents, k, true); return 0;
};
const mod = await WebAssembly.compile(fs.readFileSync(prog));
const inst = await WebAssembly.instantiate(mod, imports);
mem = inst.exports.memory;
process.exitCode = wasi.start(inst);
