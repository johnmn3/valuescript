// jspi.js — the vs.dom page host's main-thread runner (L18 C6, HOST-06): the program runs on the PAGE'S OWN THREAD, not in
// a Web Worker, suspended by JSPI (`WebAssembly.Suspending` / `WebAssembly.promising`) in its fd 0 read instead of
// blocking in Atomics.wait. The page's listener hands an event to the program by feeding its fd 0; the program resumes in
// the microtask checkpoint that follows that listener's return — inside the event's dispatch, before its default action —
// runs its own listeners, and its ops (dom.js: `pd` preventDefault, `sp` stopPropagation) are applied to the live event
// as the program writes them. So a guest `(.preventDefault e)` takes effect with no declaration ahead of time.
// The same 19 preview1 imports as worker.js; no preopened file (a vs.dom page reaches files through fetch ops). The
// text host (host.js + worker.js) stays a Worker: a program that blocks for long must not block the page.
// JavaScript by necessity (a page's only way to instantiate wasm): platform calls only, nothing decided here.
(function () {
  const EBADF = 8, ENOTCAPABLE = 76, enc = new TextEncoder();
  class Exit { constructor(c) { this.code = c; } }
  window.vsJspiSupported = typeof WebAssembly.Suspending === 'function' && typeof WebAssembly.promising === 'function';
  // a staged module over the asset server's 25 MiB file cap is stored gzipped at the same path (scripts/stage-front-end in
  // atom.broker); its first two bytes say so (1f 8b; a module starts 00 61 73 6d) and it is inflated on the way in
  async function wasmSource(url) {
    const r = await fetch(url), [peek, body] = r.body.tee(), rd = peek.getReader(), { value } = await rd.read(); rd.cancel();
    const gz = value && value.length > 1 && value[0] === 0x1f && value[1] === 0x8b;
    return new Response(gz ? body.pipeThrough(new DecompressionStream('gzip')) : body, { headers: { 'content-type': 'application/wasm' } });
  }
  // vsJspiStart(url, env: ['NAME=value'…], { out(bytes), onExit(code) }) -> { feed(bytes), close() }
  window.vsJspiStart = async function (url, env, host) {
    const args = ['program.wasm'], inq = []; let mem, inBytes = 0, closed = false, waiters = [];
    const dv = () => new DataView(mem.buffer), u8 = () => new Uint8Array(mem.buffer);
    const wake = () => { const w = waiters; waiters = []; for (const r of w) r(); };
    const strings = (list, ptrs, buf) => { const v = dv(), m = u8(); let o = buf;
      list.forEach((s, i) => { const b = enc.encode(s + '\0'); v.setUint32(ptrs + 4 * i, o, true); m.set(b, o); o += b.length; }); return 0; };
    const sizes = (list, cp, sp) => { dv().setUint32(cp, list.length, true);
      dv().setUint32(sp, list.reduce((n, s) => n + enc.encode(s).length + 1, 0), true); return 0; };
    const S = (f) => new WebAssembly.Suspending(f);
    const wasi = {
      args_sizes_get: (c, s) => sizes(args, c, s), args_get: (p, b) => strings(args, p, b),
      environ_sizes_get: (c, s) => sizes(env, c, s), environ_get: (p, b) => strings(env, p, b),
      fd_prestat_get: () => EBADF, fd_readdir: () => EBADF, fd_pread: () => EBADF, fd_pwrite: () => EBADF, path_open: () => EBADF, path_filestat_get: () => EBADF,
      path_create_directory: () => ENOTCAPABLE, path_unlink_file: () => ENOTCAPABLE,
      path_remove_directory: () => ENOTCAPABLE, path_rename: () => ENOTCAPABLE, fd_close: () => 0,
      fd_filestat_get(fd, buf) { if (fd > 2) return EBADF; u8().fill(0, buf, buf + 64); dv().setUint8(buf + 16, fd === 0 ? 0 : 2); return 0; },
      // random_get: the platform's entropy, copied in (getRandomValues refuses a view of shared memory) — L14 C3's page-CID salt
      random_get(buf, len) { const r = new Uint8Array(len); crypto.getRandomValues(r); u8().set(r, buf); return 0; },
      clock_time_get(id, _p, out) { dv().setBigUint64(out, id === 0 ? BigInt(Date.now()) * 1000000n : BigInt(Math.round(performance.now() * 1e6)), true); return 0; },
      fd_write(fd, iovs, n, nw) {
        if (fd !== 1 && fd !== 2) return EBADF;
        const v = dv(), m = u8(), parts = []; let total = 0;
        for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true); parts.push(m.slice(p, p + len)); total += len; }
        const out = new Uint8Array(total); let o = 0; for (const x of parts) { out.set(x, o); o += x.length; }
        host.out(out); v.setUint32(nw, total, true); return 0;
      },
      fd_read: S(async (fd, iovs, n, nread) => {
        if (fd !== 0) return EBADF;
        while (inBytes === 0 && !closed) await new Promise((r) => waiters.push(r));
        const v = dv(), m = u8(); let got = 0;
        for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
          while (got < len && inq.length) { const c = inq[0], k = Math.min(len - got, c.length); m.set(c.subarray(0, k), p + got); got += k;
            if (k === c.length) inq.shift(); else inq[0] = c.subarray(k); } }
        inBytes -= got; v.setUint32(nread, got, true); return 0;
      }),
      poll_oneoff: S(async (subs, events, n, nevents) => {
        let fdSub = -1, clockMs = null;
        for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = dv().getUint8(s + 8);
          if (tag === 1 && dv().getUint32(s + 16, true) === 0) fdSub = i;
          else if (tag === 0) { const ms = Number(dv().getBigUint64(s + 24, true)) / 1e6; clockMs = clockMs === null ? ms : Math.min(clockMs, ms); } }
        let ready = fdSub >= 0 && (inBytes > 0 || closed);
        if (!ready && (fdSub >= 0 || clockMs !== null)) {
          await new Promise((resolve) => { let t = null; const done = () => { if (t !== null) clearTimeout(t); resolve(); };
            if (fdSub >= 0) waiters.push(done);
            if (clockMs !== null && clockMs < 3.6e6) t = setTimeout(done, clockMs); });
          ready = fdSub >= 0 && (inBytes > 0 || closed);
        }
        const v = dv(); let k = 0;
        for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
          if ((tag === 1 && i === fdSub && ready) || (tag === 0 && !ready)) { const e = events + 32 * k++;
            u8().fill(0, e, e + 32); v.setBigUint64(e, v.getBigUint64(s, true), true); v.setUint8(e + 10, tag); } }
        v.setUint32(nevents, k, true); return 0;
      }),
      proc_exit(c) { throw new Exit(c); },
    };
    const mod = await WebAssembly.compileStreaming(wasmSource(url));
    const inst = await WebAssembly.instantiate(mod, { wasi_snapshot_preview1: wasi });
    mem = inst.exports.memory;
    WebAssembly.promising(inst.exports._start)().then(() => host.onExit(0),
      (x) => { if (x instanceof Exit) host.onExit(x.code); else { host.out(enc.encode('\r\n[trap] ' + x + '\r\n')); host.onExit(134); } });
    return { feed(bytes) { inq.push(bytes); inBytes += bytes.length; wake(); }, close() { closed = true; wake(); } };
  };
})();
