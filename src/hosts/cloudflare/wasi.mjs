// wasi.mjs — the Cloudflare host of the vs.host bridge: the 22 wasi_snapshot_preview1 imports a VSv2 program asks of
// a host, and the frame channel (L18 C8/C11; vs/src/vs/host.vs is the program's side).
//
// A Worker or Durable Object cannot block a thread (`Atomics.wait` is refused) and compiles no wasm bytes at run
// time, so the program is instantiated from a module the bundle imports, and the program's waits are suspensions:
// `fd_read` and `poll_oneoff` are JSPI `WebAssembly.Suspending` imports, the program's `_start` is a
// `WebAssembly.promising` export. While the program waits for its next request it is suspended, not blocked.
//
// A wrapper decides nothing. A message for the program (an `http` event, an answer) is JSON on its fd 0; an op the
// program asks for is a frame on its fd 1 — ESC _ vshost SP <json [rid-or-null, family, verb, arg …]> ESC \ — and is
// ONE platform call named by `ops[family][verb](rid, …args)`, whose result goes back as an `ans` message. Every other
// byte the program writes is its output (console). JavaScript because a Worker runs only JS and wasm (decided
// 2026-10-12: "we need a JS wrapper for the Worker and DO hosts … That's part of the port.").
const SUCCESS = 0, BADF = 8, NOENT = 44, NOSYS = 52;
const OPEN = new TextEncoder().encode('\x1b_vshost '), CLOSE = new TextEncoder().encode('\x1b\\');
const enc = new TextEncoder(), dec = new TextDecoder();

export class ProcExit extends Error { constructor(code) { super('proc_exit ' + code); this.code = code; } }

function indexOf(hay, needle, from = 0) {
  outer: for (let i = from; i <= hay.length - needle.length; i++) {
    for (let k = 0; k < needle.length; k++) if (hay[i + k] !== needle[k]) continue outer;
    return i;
  }
  return -1;
}

export class Program {
  // module: the WebAssembly.Module the bundle imports. opts.env: WASI environment (VS_HOST, VS_HOST_OPS …);
  // opts.ops: { family: { verb: (rid, …args) => … } }, each calling this.answer(rid, v) or this.fail(rid, why).
  constructor(module, opts = {}) {
    this.module = module; this.env = opts.env || {}; this.ops = opts.ops || {};
    this.out = opts.out || ((b) => console.log(dec.decode(b)));
    this.err = opts.err || ((b) => console.error(dec.decode(b)));
    this.inq = []; this.inBytes = 0; this.closed = false; this.waiters = [];
    this.buf = new Uint8Array(0); this.held = null; this.mem = null; this.exited = null; this.trap = null;
    this.inflight = new Set();                                      // the rids of the platform calls not answered yet (Live.idle)
  }

  // the program: instantiate and run `_start` (suspending in its reads); resolves with its exit code
  start() {
    const self = this, S = (f) => new WebAssembly.Suspending(f);
    const dv = () => new DataView(self.mem.buffer), u8 = () => new Uint8Array(self.mem.buffer);
    const environ = Object.entries(this.env).map(([k, v]) => enc.encode(`${k}=${v}\0`));
    const p1 = {
      args_sizes_get: (argc, size) => { dv().setUint32(argc, 0, true); dv().setUint32(size, 0, true); return SUCCESS; },
      args_get: () => SUCCESS,
      environ_sizes_get: (n, size) => { dv().setUint32(n, environ.length, true);
        dv().setUint32(size, environ.reduce((a, b) => a + b.length, 0), true); return SUCCESS; },
      environ_get: (ptrs, bufp) => { let o = bufp; environ.forEach((e, i) => { dv().setUint32(ptrs + 4 * i, o, true); u8().set(e, o); o += e.length; }); return SUCCESS; },
      // random_get: the platform's entropy, copied in (getRandomValues refuses a view of shared memory) — L14 C3's page-CID salt
      random_get: (buf, len) => { const r = new Uint8Array(len); crypto.getRandomValues(r); u8().set(r, buf); return SUCCESS; },
      clock_time_get: (id, _prec, out) => { dv().setBigUint64(out, id === 0 ? BigInt(Date.now()) * 1000000n : BigInt(Math.round(performance.now() * 1e6)), true); return SUCCESS; },
      fd_close: () => SUCCESS,
      fd_filestat_get: (fd, buf) => { if (fd > 2) return BADF; u8().fill(0, buf, buf + 64); dv().setUint8(buf + 16, 0); return SUCCESS; },
      fd_prestat_get: () => BADF,                 // no preopened directory: the program has no file system
      fd_readdir: () => BADF,
      fd_pread: () => BADF,                       // the runtime's wasi/pread! import (main's b600a11660): no file to read
      fd_pwrite: () => BADF,                      // its pair, imported by boot.vs since 3314983067f (the mesh link's TCB patch): no file to write
      path_create_directory: () => NOSYS, path_filestat_get: () => NOENT, path_open: () => NOENT,
      path_remove_directory: () => NOSYS, path_rename: () => NOSYS, path_unlink_file: () => NOENT,
      fd_write: (fd, iovs, n, nwritten) => {
        const v = dv(), m = u8(), parts = []; let got = 0;
        for (let i = 0; i < n; i++) { const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true); parts.push(m.slice(p, p + len)); got += len; }
        const all = new Uint8Array(got); let o = 0; for (const p of parts) { all.set(p, o); o += p.length; }
        if (fd === 1) self.take(all); else if (fd === 2) self.err(all); else return BADF;
        v.setUint32(nwritten, got, true); return SUCCESS;
      },
      fd_read: S(async (fd, iovs, n, nread) => {
        if (fd !== 0) return BADF;
        while (self.inBytes === 0 && !self.closed) await new Promise((r) => self.waiters.push(r));
        const v = dv(), m = u8(); let got = 0;
        for (let i = 0; i < n; i++) {
          const p = v.getUint32(iovs + 8 * i, true), len = v.getUint32(iovs + 8 * i + 4, true);
          got += self.drain(m, p, len);
        }
        v.setUint32(nread, got, true); return SUCCESS;
      }),
      poll_oneoff: S(async (subs, events, n, nevents) => {
        let fdSub = -1, clockMs = null;
        for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = dv().getUint8(s + 8);
          if (tag === 1 && dv().getUint32(s + 16, true) === 0) fdSub = i;
          else if (tag === 0) { const ms = Number(dv().getBigUint64(s + 24, true)) / 1e6; clockMs = clockMs === null ? ms : Math.min(clockMs, ms); } }
        let ready = fdSub >= 0 && (self.inBytes > 0 || self.closed);
        if (!ready && (fdSub >= 0 || clockMs !== null)) {
          await new Promise((resolve) => {
            let t = null;
            const done = () => { if (t !== null) clearTimeout(t); resolve(); };
            if (fdSub >= 0) self.waiters.push(done);
            if (clockMs !== null && clockMs < 3.6e6) t = setTimeout(done, clockMs);
          });
          ready = fdSub >= 0 && (self.inBytes > 0 || self.closed);
        }
        const v = dv(); let k = 0;
        for (let i = 0; i < n; i++) { const s = subs + 48 * i, tag = v.getUint8(s + 8);
          if ((tag === 1 && i === fdSub && ready) || (tag === 0 && !ready)) { const e = events + 32 * k++;
            u8().fill(0, e, e + 32); v.setBigUint64(e, v.getBigUint64(s, true), true); v.setUint8(e + 10, tag); } }
        v.setUint32(nevents, k, true); return SUCCESS;
      }),
      proc_exit: (code) => { throw new ProcExit(code); },
    };
    const instance = new WebAssembly.Instance(this.module, { wasi_snapshot_preview1: p1 });
    this.mem = instance.exports.memory;
    const run = WebAssembly.promising(instance.exports._start);
    this.exited = run().then(() => 0, (e) => { if (e instanceof ProcExit) return e.code; console.error('vs program trapped:', e && e.stack || e);
                                              this.trap = String(e && e.message ? e.message : e); return 134; })
      .finally(() => { this.closed = true; });
    return this.exited;
  }

  // ── the program's stdin: JSON lines ──
  drain(m, p, len) {
    let got = 0;
    while (got < len && this.inq.length) {
      const c = this.inq[0], k = Math.min(len - got, c.length);
      m.set(c.subarray(0, k), p + got); got += k;
      if (k === c.length) this.inq.shift(); else this.inq[0] = c.subarray(k);
    }
    this.inBytes -= got; return got;
  }
  wake() { const w = this.waiters; this.waiters = []; for (const r of w) r(); }
  deliver(msg) { const b = enc.encode(JSON.stringify(msg) + '\n'); this.inq.push(b); this.inBytes += b.length; this.wake(); }
  // a message with a TAIL (vs.host THE WIRE, BYTES CROSS AS BYTES): its line says "bytes": n and the n raw bytes follow,
  // queued as they are — fd_read copies them into the program's memory, the one copy
  deliverTail(msg, bytes) {
    const b = enc.encode(JSON.stringify({ ...msg, bytes: bytes.length }) + '\n');
    this.inq.push(b); this.inBytes += b.length;
    if (bytes.length) { this.inq.push(bytes); this.inBytes += bytes.length; }
    this.wake();
  }
  end() { this.closed = true; this.wake(); }
  answer(rid, v) { if (rid != null) { this.inflight.delete(rid); this.deliver({ t: 'ans', r: rid, v }); } }
  answerTail(rid, v, bytes) { if (rid != null) { this.inflight.delete(rid); this.deliverTail({ t: 'ans', r: rid, v }, bytes); } }
  fail(rid, e) { if (rid != null) { this.inflight.delete(rid); this.deliver({ t: 'ans', r: rid, error: String(e && e.message ? e.message : e) }); } }

  // ── the program's stdout: frames to dispatch, every other byte through. A frame `ESC _ vshost SP #<n> SP <json> ESC \`
  // has a TAIL: the n bytes after its end are its op's binary argument, its last (vs.host THE WIRE), taken by count ──
  take(bytes) {
    const b = new Uint8Array(this.buf.length + bytes.length); b.set(this.buf); b.set(bytes, this.buf.length); this.buf = b;
    for (;;) {
      if (this.held) {
        const [op, n] = this.held;
        if (this.buf.length < n) return;
        const tail = this.buf.slice(0, n); this.buf = this.buf.slice(n); this.held = null;
        this.dispatch(op, tail); continue;
      }
      const i = indexOf(this.buf, OPEN);
      if (i < 0) {
        let keep = 0;
        for (let k = Math.min(OPEN.length - 1, this.buf.length); k > 0; k--) {
          let ok = true; for (let j = 0; j < k; j++) if (this.buf[this.buf.length - k + j] !== OPEN[j]) { ok = false; break; }
          if (ok) { keep = k; break; }
        }
        if (this.buf.length > keep) this.out(this.buf.subarray(0, this.buf.length - keep));
        this.buf = this.buf.slice(this.buf.length - keep); return;
      }
      if (i > 0) this.out(this.buf.subarray(0, i));
      const j = indexOf(this.buf, CLOSE, i + OPEN.length);
      if (j < 0) { this.buf = this.buf.slice(i); return; }
      const text = dec.decode(this.buf.subarray(i + OPEN.length, j)); this.buf = this.buf.slice(j + CLOSE.length);
      const m = /^#(\d+) /.exec(text);
      let op; try { op = JSON.parse(m ? text.slice(m[0].length) : text); } catch (e) { console.error('vs.host: bad frame:', e); continue; }
      if (m) this.held = [op, Number(m[1])]; else this.dispatch(op);
    }
  }
  dispatch([rid, family, verb, ...args], tail) {                   // a frame's tail, when it has one, is the op's last argument
    if (this.retired) return;                                       // a retired program makes no platform call (Live.retire)
    const f = this.ops[family] && this.ops[family][verb];
    if (!f) { this.fail(rid, `no op ${family}/${verb}`); return; }
    if (rid != null) this.inflight.add(rid);
    if (tail) args.push(tail);
    try { const r = f(rid, ...args); if (r && typeof r.catch === 'function') r.catch((e) => this.fail(rid, e)); }
    catch (e) { this.fail(rid, e); }
  }
}

// a Response as an op's answer: {status, headers, body} — the body UTF-8 text, or base64 text for enc "b64" (enc "bytes":
// the caller answers with answerTail, bodyBytes below)
export async function shape(r, enc) {
  let body;
  if (enc === 'b64') { const u = new Uint8Array(await r.arrayBuffer()); let bin = ''; for (const b of u) bin += String.fromCharCode(b); body = btoa(bin); }
  else body = await r.text();
  return { status: r.status, headers: Object.fromEntries(r.headers), body };
}

// `random bytes n`: n bytes of the platform's CSPRNG as 2n lowercase hex digits (vs.host/random-hex; the browser page
// host's dom.js answers the same). getRandomValues fills at most 65,536 bytes a call
function randomHex(n) {
  const u = new Uint8Array(Math.max(0, Number(n) || 0));
  for (let o = 0; o < u.length; o += 65536) crypto.getRandomValues(u.subarray(o, Math.min(u.length, o + 65536)));
  let h = ''; for (const b of u) h += (b < 16 ? '0' : '') + b.toString(16);
  return h;
}

// the ops every wrapper serves with a platform call of its own: fetch, timer and random
export const commonOps = {
  random: { bytes(rid, n) { this.answer(rid, randomHex(n)); } },
  fetch: {
    // cf: the platform's own fetch option, handed over verbatim; benc 'b64': the body is base64 text of the bytes to send;
    // benc 'bytes': the body is the frame's tail; enc 'bytes': the answer's body is its tail ("body" null), never text
    get(rid, url, method, headers, body, enc, cf, benc, tail) {
      return fetch(url, { method, headers, body: benc === 'bytes' ? tail : body == null ? undefined : benc === 'b64' ? Uint8Array.from(atob(body), (c) => c.charCodeAt(0)) : body, ...(cf != null ? { cf } : {}) })
        .then(async (r) => enc === 'bytes'
          ? this.answerTail(rid, { status: r.status, headers: Object.fromEntries(r.headers), body: null }, new Uint8Array(await r.arrayBuffer()))
          : this.answer(rid, await shape(r, enc)))
        .catch((e) => this.fail(rid, e));
    },
  },
  // `timer count`: the waits this program's host answered (L15 C24 — the drivers' proof the loop's waits went through this op)
  timer: { wait(rid, ms) { setTimeout(() => { this.timerWaits = (this.timerWaits || 0) + 1; this.answer(rid, true); }, ms); },
           count(rid) { this.answer(rid, this.timerWaits || 0); } },
};

// a Ring response (the program's `respond` op arguments) as a Response
export function toResponse(status, headers, body, b64) {
  const nullBody = status === 101 || status === 204 || status === 205 || status === 304;
  let payload = null;
  if (!nullBody) payload = b64 != null ? Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)) : body;
  return new Response(payload, { status, headers: headers || {} });
}

// a Request as the program's `http` event: `body` the UTF-8 text of the bytes; bytes that are not UTF-8 text cannot be text,
// so they go as `body_b64` (base64) with `body` empty — nothing is lost either way. `keep`, when given, receives the bytes
// read (keep.bytes): the request's own body is consumed by the read, and `http forward` sends the object these bytes
const strict = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
export async function toEvent(id, request, keep) {
  const u = new URL(request.url), bytes = ['GET', 'HEAD'].includes(request.method) ? new Uint8Array(0) : new Uint8Array(await request.arrayBuffer());
  if (keep) keep.bytes = bytes;
  let body = '', body_b64;
  try { body = strict.decode(bytes); } catch (_) { let bin = ''; for (const b of bytes) bin += String.fromCharCode(b); body_b64 = btoa(bin); }
  const ev = { t: 'http', id, method: request.method, url: u.pathname + u.search, href: request.url, headers: Object.fromEntries(request.headers), body,
               remote: request.headers.get('cf-connecting-ip'), cf: request.cf ?? null };   // cf: Cloudflare's request.cf as it is
  if (body_b64 !== undefined) ev.body_b64 = body_b64;
  return ev;
}

// `http forward-socket`: a client's WebSocket upgrade answered by one this Worker makes to `url`, ONE WAY: what `url` sends
// reaches the client, and nothing of the client's reaches `url`. The upgrade sent there carries `headers`, the program's
// word, and no header, query or body of the client's request. A message from the client closes both ends (1008), so a
// public page can hold a socket its Worker opened with a credential without its visitors speaking on it. The close of
// either end closes the other; a client's close code and reason stay here (`url` sees 1000). Anything but an accepted
// upgrade is an error answer of ours, never `url`'s own response: 426 the client asked for no upgrade, 502 `url` did not
// answer, or answered another status (named; its body and headers are not passed on).
const plainAnswer = (status, why) => new Response(why + '\n', { status, headers: { 'content-type': 'text/plain' } });
async function relaySocket(request, url, headers) {
  if (!request || (request.headers.get('upgrade') || '').toLowerCase() !== 'websocket') return plainAnswer(426, 'forward-socket: the request is not a WebSocket upgrade');
  let h, up;                                                         // no answer and no log names a header's value
  try { h = new Headers(headers || {}); h.set('upgrade', 'websocket'); } catch (_) { return plainAnswer(500, 'forward-socket: a header is not one'); }
  try {
    const r = await fetch(url, { headers: h, redirect: 'manual' });  // followed, a redirect would carry the headers elsewhere
    up = r.webSocket;
    if (!up) { if (r.body) r.body.cancel().catch(() => {}); return plainAnswer(502, `forward-socket: the upgrade was answered ${r.status}`); }
  } catch (_) { return plainAnswer(502, 'forward-socket: no answer'); }
  const [theirs, ours] = Object.values(new WebSocketPair());
  let open = true;
  const shut = (ws, code, reason) => { try { ws.close(code, reason); } catch (_) {} };
  const end = (code, reason) => {
    if (!open) return;
    open = false;
    shut(ours, code >= 1000 && ![1005, 1006, 1015].includes(code) ? code : 1011, reason);   // those three are read, never sent
    shut(up, 1000, '');
  };
  if ('binaryType' in up) up.binaryType = 'arraybuffer';             // a binary message goes on as its bytes
  up.addEventListener('message', (m) => { try { ours.send(m.data); } catch (_) { end(1011, ''); } });
  up.addEventListener('close', (c) => end(c.code, c.reason));
  up.addEventListener('error', () => end(1011, ''));
  ours.addEventListener('message', () => end(1008, 'this socket takes no messages'));
  ours.addEventListener('close', () => end(1000, ''));
  ours.addEventListener('error', () => end(1011, ''));
  ours.accept(); up.accept();
  return new Response(null, { status: 101, webSocket: theirs });
}

// `http forward-url`: a client's request answered by what `url` answers a request the program describes. `headers` are the
// whole of what that request carries, so a credential among them goes to `url` alone; the body is the client's, as the bytes
// it sent; a redirect is not followed. The answer goes to the client as it comes, its body never read here: `change` is what
// the program wants of its headers — {unset: [name …], absent: {name: value} set where the answer has none, set: {name: value}}.
// No answer from `url` is a 502 of ours, with the same headers set.
async function relayUrl(bytes, url, method, headers, change) {
  const { unset = [], absent = {}, set = {} } = change || {}, hasBody = !['GET', 'HEAD'].includes(method);
  const dress = (r) => {
    const h = new Headers(r.headers);
    for (const k of unset) h.delete(k);
    for (const [k, v] of Object.entries(absent)) if (!h.has(k)) h.set(k, v);
    for (const [k, v] of Object.entries(set)) h.set(k, v);
    return new Response(r.body, { status: r.status, statusText: r.statusText, headers: h });
  };
  try { return dress(await fetch(url, { method, headers: headers || {}, body: hasBody ? bytes : undefined, redirect: 'manual' })); }
  catch (_) { return dress(plainAnswer(502, 'forward-url: no answer')); }   // no answer and no log names a header's value
}

// One live program behind a `fetch`: a request becomes an `http` event for it, its `respond` op answers the request. A
// program that traps or exits is dropped: the requests waiting on it are answered 500 with a body naming why, and the
// next request starts a fresh one. `make(env, ops)` builds a Program (not started) whose op table includes `ops`.
// With the binding VS_HOST_DEBUG=1 every response carries `x-instantiations` (programs started) and `x-memory-bytes` (the
// live program's memory), and a 500 from a trapped program names the trap — the drivers' check surface, off by default.
// THE TURN'S LIFE. A request's turn is the platform's work only while the request lives: when its client goes away, workerd
// cancels what the request started — the program's platform call in flight with it — unless the work is the request's
// ctx.waitUntil. MEASURED live on chat01 (2026-12-05 2:56 AM ET, wrangler tail): a page closed during its /deref; the
// Worker logged the request `canceled` (the Durable Object answered it), the program never got the answer of the call the
// turn had started, never answered, and the turn never ended — the next request in that isolate, a GET /, waited behind
// it with 0 ms of CPU until its client gave up 120 s later, as would every request after it. So the whole turn, its wait
// in line included, is the request's waitUntil (`ctx`, the Worker's third argument; the object's state). And should a turn
// still never end, a request waiting behind it retires the program once the RUNNING turn is older than TURN_LIMIT_MS —
// never by its own wait, which a long line makes long: the running turn's request answers 503, the program makes no
// platform call from then on (a Durable Object never has two writers), and the next turn starts a fresh instance, as after
// a trap. MEASURED: the longest turn chat01 runs is a cas-root, 12-14 s of wall clock in its Durable Object.
const TURN_LIMIT_MS = 60000;
const TURN_POLL_MS = 5000;
// A PROGRAM IS NEVER LEFT SUSPENDED. A program waiting in fd_read / poll_oneoff is a suspended JSPI stack, and V8 keeps a
// suspended stack — its instance and its linear memory with it — for as long as the isolate lives, whether or not anything
// still references the program. MEASURED in local workerd (wrangler 4.152.0, 2026-12-05): a module with a 64 MiB shared
// memory whose `promising` call stays suspended is never collected, gc() or not (4 such calls: 4 memories, 256 MiB
// resident), while one whose call finishes is; and a Durable Object idle past its eviction (75 s) is constructed afresh on
// its next request, its new program instantiated BESIDE the old one, which stays suspended in its read: one more 80 MB
// memory per eviction, never returned (chat01: 2 → 6 program memories after 4 evictions). Cloudflare counts the isolate's
// memory against 128 MB; chat01's object reset "on the first call of a warm isolate" is this. So a program the wrapper
// lets go of is ENDED, never dropped: its stdin closes (`end`), its read answers end of input, `cf/serve` returns and its
// stack unwinds — on retire (below), on `close` (a Durable Object constructed again ends its predecessor's program, do.mjs),
// and, with opts.idleMs, once the program has sat idle that long (no turn running or waiting, no platform call in flight):
// an idle object's program ends before the platform can evict the object around it. The next request starts a fresh one.
const CLOSE_WAIT_MS = 5000;

export class Live {
  constructor(make, opts = {}) { this.make = make; this.program = null; this.instantiations = 0; this.nextId = 0; this.turn = Promise.resolve();
                                 this.running = null; this.queued = 0; this.idleMs = opts.idleMs || 0; this.idleT = null; this.after = null; }
  start(env) {
    // this program's requests: id -> {resolve: the resolver of its Response, request: the platform's Request (null for a
    // socket's event), bytes: its body as read}
    const pending = new Map();
    const p = this.make(env, { http: {
      respond(rid, id, status, headers, body, b64) {
        const e = pending.get(id); if (e) { pending.delete(id); e.resolve(toResponse(status, headers, body, b64)); } },
      // `http forward id binding name url` (vs.host/forward!, H2): the request answered by what the Durable Object `name`
      // of namespace `binding` answers for the request itself — the platform's Request, unchanged, to the object's stub,
      // and its Response returned unchanged, so a WebSocket upgrade's 101 and socket reach the client. The program picks
      // the object; nothing crosses it. A body the event already read goes as those bytes; `headers` (an object, or null)
      // are set over the request's own (the Worker's word to the object: x-domain-id …)
      forward(rid, id, binding, name, url, headers) {
        const e = pending.get(id); if (!e) return;
        pending.delete(id);
        const ns = env && env[binding];
        if (!ns || typeof ns.idFromName !== 'function') { e.resolve(new Response(`no durable object binding ${binding}\n`, { status: 500 })); return; }
        const r = e.request, hasBody = !['GET', 'HEAD'].includes(r.method), more = headers && Object.keys(headers).length;
        let req = r;
        if (hasBody || more) {
          const h = new Headers(r.headers); if (more) for (const [k, v] of Object.entries(headers)) h.set(k, String(v));
          req = new Request(url || r.url, { method: r.method, headers: h, body: hasBody ? e.bytes : undefined });
        } else if (url) req = new Request(url, r);
        e.resolve(ns.get(ns.idFromName(name)).fetch(req).catch((err) => new Response(`forward: ${err && err.message || err}\n`, { status: 502 })));
      },
      // `http forward-socket id url headers` (vs.cf.worker/forward-socket!): the WebSocket upgrade `id` answered by the
      // socket `url` answers an upgrade with, one way (relaySocket)
      'forward-socket'(rid, id, url, headers) {
        const e = pending.get(id); if (!e) return;
        pending.delete(id);
        e.resolve(relaySocket(e.request, url, headers));
      },
      // `http forward-url id url method headers change` (vs.cf.worker/forward-url!): the request `id` answered by what
      // `url` answers (relayUrl). The program's turn ends here, not when `url` answers: nothing waits in line behind it
      'forward-url'(rid, id, url, method, headers, change) {
        const e = pending.get(id); if (!e) return;
        pending.delete(id);
        e.resolve({ later: relayUrl(e.bytes, url, method || (e.request && e.request.method) || 'GET', headers, change) });
      } } });
    p.pending = pending; this.instantiations++;
    p.start().then((code) => {
      if (this.program === p) this.program = null;
      // the trap's message is the Worker's log (console.error above), not a client's: only under VS_HOST_DEBUG=1 does the 500 body name it
      const why = !(env && env.VS_HOST_DEBUG === '1') ? 'failed' : p.trap ? `trapped: ${p.trap}` : `exited with code ${code}`;
      for (const e of pending.values()) e.resolve(new Response(`vs program ${why}\n`, { status: 500, headers: { 'content-type': 'text/plain' } }));
      pending.clear();
    });
    return p;
  }
  // ONE request inside the program at a time, in arrival order. A platform call (a binding's or a Durable Object's fetch)
  // belongs to the request whose turn starts it, and workerd cancels it once that request's response is done; the program
  // answers one event after another, so with two requests in flight the second's call was started in the first's turn and
  // cancelled with it — MEASURED in local workerd: the chat page's parallel jspi.js / dom.js, one 200, the other "the
  // Worker's code had hung" 500. The order of delivery is all this changes: the program decides every answer. A request
  // the program forwards to a URL (`http forward-url`) leaves the program at once: its call was started in its own turn, and
  // the wrapper alone awaits it, so any number of them overlap.
  fetch(request, env, ctx) {
    const turn = this.take(request, env);
    if (ctx && typeof ctx.waitUntil === 'function') ctx.waitUntil(turn.catch(() => {}));   // THE TURN'S LIFE, above
    return turn;
  }
  async take(request, env) {
    const id = ++this.nextId, keep = {}, event = await toEvent(id, request, keep);
    const r = await this.turnOf(id, event, env, { request, bytes: keep.bytes });
    return r.later ? this.shown(await r.later, env, r.program) : r;   // the turn is over; the answer comes when `url` gives it (http forward-url)
  }
  // a platform event that is not a request — a socket's message or close (do.mjs) — as ONE turn like a request's: the
  // event carries the turn's id, and the program ends the turn with a respond of that id (vs.host next-request does).
  // An object whose program ended idle (A PROGRAM IS NEVER LEFT SUSPENDED) keeps its hibernated sockets: their next
  // event starts a fresh program, as a request does
  event(ev, env) {
    const id = ++this.nextId;
    return this.turnOf(id, { ...ev, id }, env, { request: null, bytes: null });
  }
  async turnOf(id, event, env, src) {
    this.queued++; this.disarm();
    try {
      const before = this.turn; let done; this.turn = new Promise((r) => { done = r; });
      await this.inLine(before);
      const running = { id, since: Date.now(), done };
      this.running = running;
      try { return await this.deliverOne(id, event, env, src); }
      finally { if (this.running === running) this.running = null; done(); }
    } finally { this.queued--; this.arm(); }
  }
  // wait for the turn ahead; retire the program when the running turn is older than TURN_LIMIT_MS
  async inLine(before) {
    let over = false; before.then(() => { over = true; });
    while (!over) {
      let t; await Promise.race([before, new Promise((r) => { t = setTimeout(r, TURN_POLL_MS); })]); clearTimeout(t);
      const r = this.running;
      if (!over && r && Date.now() - r.since > TURN_LIMIT_MS) this.retire(r);
    }
  }
  retire(running) {
    const p = this.program;
    console.error(`vs program retired: turn ${running.id} did not end in ${Date.now() - running.since} ms`);
    if (p) this.drop(p, 'vs program retired: a turn did not end\n');
    if (this.running === running) this.running = null;
    running.done();
  }
  // let go of program p: it makes no platform call from now on, its requests answer 503, and its stdin closes so it ends
  // (A PROGRAM IS NEVER LEFT SUSPENDED, above)
  drop(p, why) {
    p.retired = true; if (this.program === p) this.program = null;
    for (const e of p.pending.values()) e.resolve(new Response(why, { status: 503, headers: { 'content-type': 'text/plain' } }));
    p.pending.clear();
    p.end();
  }
  // end the live program (a Durable Object constructed again, do.mjs); resolves once it has exited, or after CLOSE_WAIT_MS
  close(why) {
    this.disarm();
    const p = this.program;
    if (!p) return Promise.resolve();
    console.error(`vs program ended: ${why}`);
    this.drop(p, `vs program ended: ${why}\n`);
    let t; return Promise.race([p.exited, new Promise((r) => { t = setTimeout(r, CLOSE_WAIT_MS); })]).finally(() => clearTimeout(t));
  }
  arm() { if (this.idleMs && this.program && !this.queued) { this.disarm(); this.idleT = setTimeout(() => this.idle(), this.idleMs); } }
  disarm() { if (this.idleT !== null) { clearTimeout(this.idleT); this.idleT = null; } }
  idle() {
    this.idleT = null;
    const p = this.program;
    if (!p || this.queued || this.running) return;
    if (p.inflight.size) { this.arm(); return; }                   // a platform call in flight (a timer, an alarm): not idle yet
    this.close(`idle ${this.idleMs} ms`);
  }
  async deliverOne(id, event, env, src) {
    if (!this.program && this.after) { const a = this.after; this.after = null; await a; }   // a predecessor's program ends first (close)
    this.program ??= this.start(env);                              // after the await: nothing between choosing the program and delivering to it
    const p = this.program, response = new Promise((resolve) => p.pending.set(id, { resolve, request: src && src.request, bytes: src && src.bytes }));
    p.deliver(event);
    const r = await response;
    if (r.later) return { later: r.later, program: p };
    return this.shown(r, env, p);
  }
  shown(r, env, p) {
    if (r.status === 101 || r.webSocket) return r;                // an accepted socket (ws accept, an object's forwarded 101): as it is
    const out = new Response(r.body, r);
    if (env && env.VS_HOST_DEBUG === '1') {
      if (!out.headers.has('x-instantiations')) out.headers.set('x-instantiations', String(this.instantiations));   // a response forwarded from a Durable Object keeps its own
      if (!out.headers.has('x-memory-bytes')) out.headers.set('x-memory-bytes', String(p.mem.buffer.byteLength));
    }
    return out;
  }
}

// the ops a Worker or Durable Object serves from its bindings: kv (a KV namespace binding, or the object's own
// synchronous storage), do (a Durable Object stub's fetch), sql (the object's SQLite storage). Each is ONE platform call.
//   kv:  get/put/delete/list with `ns` — "" the object's own storage.kv when there is one, else the binding `KV`;
//        otherwise the binding named `ns`
//   do:  fetch binding name url method headers body [enc] -> {status headers body}
//   binding: fetch name url method headers body [enc] [benc] -> {status headers body} (a service or assets binding;
//        benc "b64": the body is base64 text of the bytes to send)
//   analytics: write name blobs doubles indexes
//   sql: exec text params -> [row-object …]
//   idb: get/put/delete/keys store k [v] — the browser's IndexedDB verbs over the object's own storage (L14 C16)
// W1. An object's own storage (ctx.storage.kv) has no TTL and no metadata: a put with either keeps them WITH the value,
// as an envelope {__vs_kv: 1, v, exp, meta} (exp: seconds since 1970, KV's `expiration`; expirationTtl is counted from the
// put), and get / getx / list / listx honor them as a KV binding does — an expired key reads absent and is deleted, a
// listing names each key's metadata and expiration. A put without either stores the value as it is.
const KV_ENV = '__vs_kv';
function kvWrap(v, opts) {
  if (!opts) return v;
  const exp = opts.expiration != null ? Number(opts.expiration)
            : opts.expirationTtl != null ? Math.floor(Date.now() / 1000) + Number(opts.expirationTtl) : null;
  const meta = opts.metadata ?? null;
  return exp === null && meta === null ? v : { [KV_ENV]: 1, v, exp, meta };
}
function kvOpen(raw) {                         // a stored value as {v, exp, meta}; null when absent or expired
  if (raw == null) return null;
  if (typeof raw === 'object' && raw[KV_ENV] === 1) return raw.exp != null && raw.exp * 1000 <= Date.now() ? null : raw;
  return { v: raw, exp: null, meta: null };
}
function kvSyncList(kv, prefix) {              // [[key, {v, exp, meta}] …] unexpired, in the storage's order; the expired deleted
  const live = [], dead = [];
  for (const [k, raw] of kv.list({ prefix })) { const e = kvOpen(raw); if (e) live.push([k, e]); else dead.push(k); }
  for (const k of dead) kv.delete(k);
  return live;
}
function kvSyncGet(kv, k) { const raw = kv.get(k), e = kvOpen(raw); if (!e && raw != null) kv.delete(k); return e; }

export function bindingOps(env, storage) {
  const kvOf = (ns) => {
    if (ns === '' && storage && storage.kv) return { sync: storage.kv };
    const b = env[ns === '' ? 'KV' : ns];
    if (!b) throw new Error(`no kv binding ${ns || 'KV'}`);
    return { async: b };
  };
  // d1 (H3): a D1 database binding, each verb ONE call on it. A statement is [sql, params]; params are JSON values
  // (number, string, boolean, null). A row is an object {column value}, a BLOB column's value an array of its bytes.
  //   exec binding sql params  -> {results: [row …], changes, last_row_id}   (prepare(sql).bind(…params).all())
  //   first binding sql params -> the first row, or null                     (prepare(sql).bind(…params).first())
  //   batch binding stmts      -> [{results, changes, last_row_id} …], one per statement, in one transaction (DB.batch)
  const d1Of = (name) => {
    const b = env[name];
    if (!b || typeof b.prepare !== 'function') throw new Error(`no d1 binding ${name}`);
    return b;
  };
  const d1Val = (v) => v instanceof ArrayBuffer ? Array.from(new Uint8Array(v))
                     : ArrayBuffer.isView(v) ? Array.from(new Uint8Array(v.buffer, v.byteOffset, v.byteLength)) : v;
  const d1Row = (r) => { if (r == null) return null; const o = {}; for (const [k, v] of Object.entries(r)) o[k] = d1Val(v); return o; };
  const d1Res = (r) => ({ results: (r.results || []).map(d1Row), changes: r.meta?.changes ?? 0, last_row_id: r.meta?.last_row_id ?? null });
  const d1Stmt = (db, sql, params) => db.prepare(sql).bind(...(params || []));
  const ops = {
    kv: {
      async get(rid, ns, k) { const kv = kvOf(ns); this.answer(rid, kv.sync ? (kvSyncGet(kv.sync, k)?.v ?? null) : await kv.async.get(k)); },
      // getx: {value, metadata} — a binding's getWithMetadata; the object's own storage, the put's envelope (W2)
      async getx(rid, ns, k) {
        const kv = kvOf(ns);
        if (kv.sync) { const e = kvSyncGet(kv.sync, k); this.answer(rid, { value: e ? e.v : null, metadata: e ? e.meta : null }); return; }
        const r = await kv.async.getWithMetadata(k);
        this.answer(rid, { value: r.value ?? null, metadata: r.metadata ?? null });
      },
      async put(rid, ns, k, v, opts) { const kv = kvOf(ns); const o = opts && Object.keys(opts).length ? opts : null;
        if (kv.sync) kv.sync.put(k, kvWrap(v, o)); else if (o) await kv.async.put(k, v, o); else await kv.async.put(k, v); this.answer(rid, true); },
      async delete(rid, ns, k) { const kv = kvOf(ns); if (kv.sync) kv.sync.delete(k); else await kv.async.delete(k); this.answer(rid, true); },
      async listx(rid, ns, prefix, limit, cursor) {        // as the namespace answers: a binding's one page, or the object's whole listing
        const kv = kvOf(ns);
        if (kv.sync) { this.answer(rid, { keys: kvSyncList(kv.sync, prefix).map(([k, e]) => ({ name: k, metadata: e.meta, ...(e.exp != null ? { expiration: e.exp } : {}) })) }); return; }   // no pages: {keys} only — vs.cf.kv cuts the page
        const o = { prefix }; if (limit) o.limit = limit; if (cursor) o.cursor = cursor;
        const r = await kv.async.list(o);
        this.answer(rid, { keys: r.keys.map((k) => ({ name: k.name, metadata: k.metadata ?? null, ...(k.expiration != null ? { expiration: k.expiration } : {}) })), list_complete: r.list_complete, cursor: r.cursor ?? null });
      },
      async list(rid, ns, prefix) {                        // the names under `prefix`, in the namespace's order
        const kv = kvOf(ns);
        this.answer(rid, kv.sync ? kvSyncList(kv.sync, prefix).map(([k]) => k) : (await kv.async.list({ prefix })).keys.map((k) => k.name));
      },
    },
    do: {
      async fetch(rid, binding, name, url, method, headers, body, enc) {
        const ns = env[binding]; if (!ns) throw new Error(`no durable object binding ${binding}`);
        const r = await ns.get(ns.idFromName(name)).fetch(url, { method, headers, body: body ?? undefined });
        this.answer(rid, await shape(r, enc));
      },
    },
    analytics: {                                 // an Analytics Engine binding's writeDataPoint
      write(rid, name, blobs, doubles, indexes) {
        const b = env[name]; if (!b || typeof b.writeDataPoint !== 'function') throw new Error(`no analytics binding ${name}`);
        b.writeDataPoint({ blobs, doubles, indexes }); this.answer(rid, true);
      },
    },
    binding: {                                   // a service or assets binding's fetch (env.ASSETS.fetch …)
      async fetch(rid, name, url, method, headers, body, enc, benc) {   // benc 'b64': the body is base64 text of the bytes to send
        const b = env[name]; if (!b || typeof b.fetch !== 'function') throw new Error(`no fetcher binding ${name}`);
        const r = await b.fetch(url, { method, headers, body: body == null ? undefined : benc === 'b64' ? Uint8Array.from(atob(body), (c) => c.charCodeAt(0)) : body });
        this.answer(rid, await shape(r, enc));
      },
    },
    d1: {
      async exec(rid, name, sql, params) { const db = d1Of(name); this.answer(rid, d1Res(await d1Stmt(db, sql, params).all())); },
      async first(rid, name, sql, params) { const db = d1Of(name); this.answer(rid, d1Row(await d1Stmt(db, sql, params).first())); },
      async batch(rid, name, stmts) {
        const db = d1Of(name);
        this.answer(rid, (await db.batch((stmts || []).map(([sql, params]) => d1Stmt(db, sql, params)))).map(d1Res));
      },
    },
  };
  if (storage && storage.sql) {
    ops.sql = { exec(rid, text, params) { this.answer(rid, storage.sql.exec(text, ...(params || [])).toArray()); } };
  }
  if (storage && storage.kv) {
    // idb over the object's own storage (L14 C16): the browser's IndexedDB verbs, a key `store` NUL `key` — one call each
    const key = (store, k) => store + '\u0000' + k;
    ops.idb = {
      get(rid, store, k) { this.answer(rid, storage.kv.get(key(store, k)) ?? null); },
      put(rid, store, k, v) { storage.kv.put(key(store, k), v); this.answer(rid, null); },
      delete(rid, store, k) { storage.kv.delete(key(store, k)); this.answer(rid, null); },
      keys(rid, store) { this.answer(rid, [...storage.kv.list({ prefix: key(store, '') })].map(([k]) => k.slice(store.length + 1))); },
    };
  }
  return ops;
}

// `this` of an op is the Program: bind a table of ops to it
export function bindOps(program, table) {
  const out = {};
  for (const [fam, verbs] of Object.entries(table)) {
    out[fam] = {};
    for (const [verb, f] of Object.entries(verbs)) out[fam][verb] = (...a) => f.apply(program, a);
  }
  return out;
}

// the WASI environment of a program: every string binding (the Worker's [vars] and secrets), whatever the deployment
// sets in the binding VS_ENV (a JSON object of strings), and the host's announcement
export function envOf(env, announce) {
  const strings = {};
  for (const [k, v] of Object.entries(env || {})) if (typeof v === 'string' && k !== 'VS_ENV') strings[k] = v;   // [vars] and secrets
  return { ...strings, ...(env && env.VS_ENV ? JSON.parse(env.VS_ENV) : {}), ...announce };
}
