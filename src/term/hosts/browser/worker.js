// The guest's thread of the browser host: the unchanged program with a preview1 of the 19 functions every VS artifact
// imports — args and environ from the session, fd 0 from the ring, fd 1/2 to the page (one message per fd_write, so
// a redraw reaches xterm whole), clocks, poll over the ring and a clock. No preopen (slurp throws) — unless serve.py
// serves a file (`vs edit --browser`, vs/term/SCOPE-DECISIONS.md decision 7): then that one file is the preopened `/`
// (fd 3), its name is the program's argument, and each write to it is PUT to serve.py before fd_write returns. The
// filesystem calls an artifact built from today's kernel also imports (decision 8) read that `/` as what it is — the
// one file's stat and its listing; nothing in it is made, moved or removed (ENOTCAPABLE).
let mem, ctl, data, SIZE, env, args = ['program.wasm'], file = null, nextFd = 4;
const EBADF = 8, EIO = 29, ENOENT = 44, ENOTCAPABLE = 76, files = {};   // files: an open fd -> { data, pos, write, dirty }
const dv = () => new DataView(mem.buffer), u8 = () => new Uint8Array(mem.buffer);
const avail = () => (Atomics.load(ctl, 0) - Atomics.load(ctl, 1)) | 0, closed = () => Atomics.load(ctl, 2) === 1;
const enc = new TextEncoder();
// a staged module over the asset server's 25 MiB file cap is stored gzipped at the same path (scripts/stage-front-end in
// atom.broker); its first two bytes say so (1f 8b; a module starts 00 61 73 6d) and it is inflated on the way in
async function wasmSource(url) {
  const r = await fetch(url), [peek, body] = r.body.tee(), rd = peek.getReader(), { value } = await rd.read(); rd.cancel();
  const gz = value && value.length > 1 && value[0] === 0x1f && value[1] === 0x8b;
  return new Response(gz ? body.pipeThrough(new DecompressionStream('gzip')) : body, { headers: { 'content-type': 'application/wasm' } });
}
// Wait for input. The write index ctl[0] is the sequence word: read ONCE, emptiness judged against that value, the wait on
// that same value — a producer's write (data, then the index, then the notify) between check and wait changes the word, so
// the wait returns at once. (Re-reading the word after the check lost that wake-up.)
function waitInput(ms) { const s = Atomics.load(ctl, 0); if (((s - Atomics.load(ctl, 1)) | 0) === 0 && !closed()) Atomics.wait(ctl, 0, s, ms); }
function strings(list, ptrs, buf) { const v = dv(), m = u8(); let o = buf;
  list.forEach((s, i) => { const b = enc.encode(s + '\0'); v.setUint32(ptrs + 4 * i, o, true); m.set(b, o); o += b.length; }); return 0; }
function sizes(list, cp, sp) { const v = dv(); v.setUint32(cp, list.length, true);
  v.setUint32(sp, list.reduce((n, s) => n + enc.encode(s).length + 1, 0), true); return 0; }
function save(f) { const x = new XMLHttpRequest(); x.open('PUT', 'file', false);   // synchronous: the guest waits for the disk
  try { x.send(f.data); } catch (_) { return false; }
  if (x.status !== 204) return false; file.data = f.data; f.dirty = false; return true; }
class Exit { constructor(c) { this.code = c; } }
const wasi = {
  args_sizes_get: (c, s) => sizes(args, c, s), args_get: (p, b) => strings(args, p, b),
  environ_sizes_get: (c, s) => sizes(env, c, s), environ_get: (p, b) => strings(env, p, b),
  fd_prestat_get(fd, buf) { if (fd !== 3 || !file) return EBADF; dv().setUint32(buf, 0, true); dv().setUint32(buf + 4, 1, true); return 0; },
  path_open(dir, _df, p, len, oflags, rights, _ri, _ff, out) {
    if (dir !== 3 || !file) return EBADF;
    if (new TextDecoder().decode(u8().slice(p, p + len)) !== file.name || (!file.data && !(oflags & 1))) return ENOENT;
    const trunc = !!(oflags & 8) || !file.data;   // O_TRUNC, or O_CREAT of a file not there yet
    files[nextFd] = { data: trunc ? new Uint8Array(0) : file.data, pos: 0, write: (rights & 64n) !== 0n, dirty: trunc };
    dv().setUint32(out, nextFd++, true); return 0;
  },
  fd_close(fd) { const f = files[fd]; delete files[fd]; return f && f.write && f.dirty && !save(f) ? EIO : 0; },
  fd_read(fd, iovs, n, nread) {
    const f = files[fd], v = dv(), m = u8(); let got = 0;
    if (f) { for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), k = Math.min(v.getUint32(iovs + 8 * i + 4, true), f.data.length - f.pos);
        m.set(f.data.subarray(f.pos, f.pos + k), p); f.pos += k; got += k; }
      v.setUint32(nread, got, true); return 0; }
    if (fd !== 0) return EBADF;
    while (avail() === 0 && !closed()) waitInput(Infinity);
    let ri = Atomics.load(ctl, 1);
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
      // what the ring holds, up to len, in one or two copies around its wrap, the read index stored once
      const k = Math.min(len, avail()), at = ((ri % SIZE) + SIZE) % SIZE, first = Math.min(k, SIZE - at);
      m.set(data.subarray(at, at + first), p); if (k > first) m.set(data.subarray(0, k - first), p + first);
      ri = (ri + k) | 0; Atomics.store(ctl, 1, ri); got += k; }
    v.setUint32(nread, got, true); return 0;
  },
  fd_pread(fd, iovs, n, offset, nread) {   // fd_read at an offset, the position left where it was (the runtime's wasi/pread!)
    const f = files[fd], v = dv(), m = u8(); let got = 0, pos = Number(offset);
    if (!f) return EBADF;
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), k = Math.max(0, Math.min(v.getUint32(iovs + 8 * i + 4, true), f.data.length - pos));
      m.set(f.data.subarray(pos, pos + k), p); pos += k; got += k; }
    v.setUint32(nread, got, true); return 0;
  },
  fd_pwrite(fd, iovs, n, offset, nw) {   // fd_write at an offset, the position left where it was (fd_pread's pair; every
                                          // artifact imports it: without it the instantiate refused every program)
    const f = files[fd], v = dv(), m = u8(); let total = 0, pos = Number(offset);
    if (!(f && f.write)) return EBADF;
    const parts = [];
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
      parts.push(m.slice(p, p + len)); total += len; }
    const d = new Uint8Array(Math.max(f.data.length, pos + total)); d.set(f.data);
    for (const x of parts) { d.set(x, pos); pos += x.length; }
    f.data = d; f.dirty = true; if (!save(f)) return EIO;
    v.setUint32(nw, total, true); return 0;
  },
  fd_write(fd, iovs, n, nw) {
    const f = files[fd];
    if (!(f && f.write) && fd !== 1 && fd !== 2) return EBADF;
    const v = dv(), m = u8(); const parts = []; let total = 0;
    for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
      parts.push(m.slice(p, p + len)); total += len; }
    const out = new Uint8Array(total); let o = 0; for (const x of parts) { out.set(x, o); o += x.length; }
    if (f) { const d = new Uint8Array(Math.max(f.data.length, f.pos + total)); d.set(f.data); d.set(out, f.pos);
      f.data = d; f.pos += total; f.dirty = true; if (!save(f)) return EIO; }
    else postMessage({ out });
    v.setUint32(nw, total, true); return 0;
  },
  path_filestat_get(dir, _fl, p, len, buf) {
    if (dir !== 3 || !file) return EBADF;
    if (new TextDecoder().decode(u8().slice(p, p + len)) !== file.name || !file.data) return ENOENT;
    u8().fill(0, buf, buf + 64); dv().setUint8(buf + 16, 4); dv().setBigUint64(buf + 32, BigInt(file.data.length), true); return 0; },
  fd_readdir(fd, buf, len, cookie, used) {   // one dirent (next, ino, namlen, type: regular) and the name, from cookie 0
    if (fd !== 3 || !file) return EBADF;
    const name = enc.encode(file.name), ent = new Uint8Array(24 + name.length), v = new DataView(ent.buffer);
    v.setBigUint64(0, 1n, true); v.setUint32(16, name.length, true); v.setUint8(20, 4); ent.set(name, 24);
    const n = cookie === 0n && file.data ? Math.min(len, ent.length) : 0;
    u8().set(ent.subarray(0, n), buf); dv().setUint32(used, n, true); return 0; },
  path_create_directory: () => ENOTCAPABLE, path_unlink_file: () => ENOTCAPABLE,
  path_remove_directory: () => ENOTCAPABLE, path_rename: () => ENOTCAPABLE,
  fd_filestat_get(fd, buf) { const f = files[fd]; if (!f && fd > 2) return EBADF; u8().fill(0, buf, buf + 64);
    dv().setUint8(buf + 16, f ? 4 : fd === 0 ? 0 : 2); if (f) dv().setBigUint64(buf + 32, BigInt(f.data.length), true); return 0; },
  // random_get: the platform's entropy, copied in (getRandomValues refuses a view of shared memory) — L14 C3's page-CID salt
  random_get(buf, len) { const r = new Uint8Array(len); crypto.getRandomValues(r); u8().set(r, buf); return 0; },
  clock_time_get(id, _p, out) { const ns = id === 0 ? BigInt(Date.now()) * 1000000n : BigInt(Math.round(performance.now() * 1e6));
    dv().setBigUint64(out, ns, true); return 0; },
  poll_oneoff(subs, events, n, nevents) {
    const v = dv(); let fdSub = -1, clockNs = null;
    for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
      if (tag === 1 && v.getUint32(s + 16, true) === 0) fdSub = i;
      else if (tag === 0) { const t = Number(v.getBigUint64(s + 24, true)); clockNs = clockNs === null ? t : Math.min(clockNs, t); } }
    // wait on the ring's write count (an input byte wakes it) for at most the clock's timeout
    if (fdSub < 0) Atomics.wait(ctl, 0, Atomics.load(ctl, 0), clockNs === null ? Infinity : clockNs / 1e6);   // a clock alone: sleep (an input byte may end it early)
    else waitInput(clockNs === null ? Infinity : clockNs / 1e6);
    const ready = fdSub >= 0 && (avail() > 0 || closed()); let k = 0;
    for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
      if ((tag === 1 && i === fdSub && ready) || (tag === 0 && !ready)) { const e = events + 32 * k++;
        u8().fill(0, e, e + 32); v.setBigUint64(e, v.getBigUint64(s, true), true); v.setUint8(e + 10, tag); } }
    v.setUint32(nevents, k, true); return 0;
  },
  proc_exit(c) { throw new Exit(c); },
};
onmessage = async (e) => {
  ({ env } = e.data); ctl = new Int32Array(e.data.sab, 0, 4); data = new Uint8Array(e.data.sab, 16); SIZE = data.length;
  // the module compiles while the file is asked for: awaited first, the compile waited on that answer (on a chat page,
  // 'file' reaches the Worker behind the page's /deref: 222-376 ms before each client's compile began)
  const compiling = WebAssembly.compileStreaming(wasmSource(e.data.url));
  // serve.py --file: the one file of `/`. A vs.dom page (dom.js) has no file edge and says so (file: false): it is not
  // asked for, so a site that serves no /file answers no 404 (MEASURED 2026-10-26)
  const r = e.data.file === false ? null : await fetch('file'), name = r && r.headers.get('X-Veil-File');
  if (name != null) { file = { name: decodeURIComponent(name), data: r.ok ? new Uint8Array(await r.arrayBuffer()) : null }; args = ['program.wasm', file.name]; }
  else if (r) await r.arrayBuffer();   // no file: the (empty) body read all the same — left unread, the request is aborted
                                       // when this worker is terminated (a page that starts and stops workers saw one
                                       // net::ERR_ABORTED each)
  const mod = await compiling;
  const inst = await WebAssembly.instantiate(mod, { wasi_snapshot_preview1: wasi });
  mem = inst.exports.memory;
  let code = 0;
  try { inst.exports._start(); } catch (x) { if (x instanceof Exit) code = x.code; else { postMessage({ out: enc.encode('\r\n[trap] ' + x + '\r\n') }); code = 134; } }
  postMessage({ exit: code });
};
