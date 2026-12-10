#!/usr/bin/env -S node --no-warnings
// vs-serve-node — the Node host of the vs.host bridge (L18 C3/C4; vs/src/vs/host.vs is the program's side).
//   vs/term/hosts/node/vs-serve-node.mjs [--port N] [--env NAME=VALUE]… <program.wasm>
// The program is the unchanged linked module, run by worker.mjs (bridge mode: its stdout comes here, its stdin is a
// ring this thread fills). This thread owns the platform: a node:http server whose every request becomes an `http`
// event on the program's fd 0, and the platform calls the program asks for as frames on its stdout —
//   ESC _ vshost SP <json [rid-or-null, family, verb, arg …]> ESC \
// — `http respond`, `fetch get`, `timer wait`, `random bytes`, and `ws` (accept, send, send-tag, close: a WebSocket
// upgrade is delivered as the `http` event it is; `ws accept` answers it with the 101 and keeps the socket, whose
// messages and close come back as `ws-message` / `ws-close` events — RFC 6455 framing over node:http's upgrade socket).
// Other stdout bytes pass through. Nothing is decided here: a request is delivered whole, an op is one platform call,
// its answer the call's result. JavaScript because Node runs only JS and wasm (2026-10-12: "For node, we can use JS").
import { Worker } from 'node:worker_threads';
import http from 'node:http';
import crypto from 'node:crypto';
const argv = process.argv.slice(2), env = { VS_HOST: 'node', VS_HOST_OPS: 'http,fetch,timer,random,ws' };
let port = 0, prog = null;
for (let i = 0; i < argv.length; i++) {
  if (argv[i] === '--port') port = Number(argv[++i]);
  else if (argv[i] === '--env') { const [k, ...v] = argv[++i].split('='); env[k] = v.join('='); }
  else prog = argv[i];
}
if (!prog) { process.stderr.write('usage: vs-serve-node.mjs [--port N] [--env NAME=VALUE]… <program.wasm>\n'); process.exit(2); }

const SIZE = 1 << 20, sab = new SharedArrayBuffer(16 + SIZE);   // ctl: [0] bytes written, [1] bytes read, [2] input closed
const ctl = new Int32Array(sab, 0, 4), ring = new Uint8Array(sab, 16);
const pending = [];                                              // encoded lines (and tails) waiting for room in the ring
// what fits goes in now, the rest as the guest reads (a tail larger than the ring arrives in parts: the guest's reader
// counts its bytes), each part copied into the ring by one or two set()s around its wrap
function pump() {
  while (pending.length) {
    const b = pending[0], wi = Atomics.load(ctl, 0), room = SIZE - ((wi - Atomics.load(ctl, 1)) | 0);
    if (room <= 0) { setTimeout(pump, 2); return; }                                           // the guest reads it
    const n = Math.min(room, b.length), at = ((wi % SIZE) + SIZE) % SIZE, first = Math.min(n, SIZE - at);
    ring.set(b.subarray(0, first), at); if (n > first) ring.set(b.subarray(first, n), 0);
    Atomics.store(ctl, 0, (wi + n) | 0); Atomics.notify(ctl, 0);
    if (n < b.length) { pending[0] = b.subarray(n); setTimeout(pump, 2); return; }
    pending.shift();
  }
}
const push = (b) => { pending.push(b); if (pending.length === 1) pump(); };
const send = (m) => push(Buffer.from(JSON.stringify(m) + '\n'));
// a message with a TAIL (vs.host THE WIRE, BYTES CROSS AS BYTES): its line says "bytes": n, the n raw bytes follow it
const sendTail = (m, bytes) => { push(Buffer.from(JSON.stringify({ ...m, bytes: bytes.length }) + '\n')); if (bytes.length) push(bytes); };
const answer = (rid, v) => rid != null && send({ t: 'ans', r: rid, v });
const answerTail = (rid, v, bytes) => rid != null && sendTail({ t: 'ans', r: rid, v }, bytes);
const fail = (rid, e) => rid != null && send({ t: 'ans', r: rid, error: String(e && e.cause && e.cause.code ? `${e}: ${e.cause.code}` : e) });

const strict = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
const responses = new Map();                                     // request id -> the node:http response
let nextId = 0, timerWaits = 0;                                  // timerWaits: `timer wait`s answered
const server = http.createServer((req, res) => {
  const chunks = [];
  req.on('data', (c) => chunks.push(c));
  req.on('end', () => {
    const id = ++nextId, bytes = Buffer.concat(chunks); responses.set(id, res);
    // `body` the UTF-8 text of the bytes; bytes that are not UTF-8 text go as `body_b64` (base64) with `body` empty — nothing is lost
    let body = '', body_b64; try { body = strict.decode(bytes); } catch (_) { body_b64 = bytes.toString('base64'); }
    send({ t: 'http', id, method: req.method, url: req.url, href: `http://${req.headers.host}${req.url}`, headers: req.headers, body,
           ...(body_b64 !== undefined ? { body_b64 } : {}), remote: req.socket.remoteAddress });
  });
});

// ── ws: upgrades held until the program answers; accepted sockets by id ──
const WS_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const upgrades = new Map();                                      // request id -> {req, sock, head}: an upgrade not yet answered
const sockets = new Map();                                       // socket id -> {sock, tags, buf, parts, closing}
// a respond to an upgrade request the program did not accept: the response written on the raw socket, which then closes
function rawResponse(id, sock) {
  let status = 200, headers = {};
  return {
    writeHead(st, hs) { status = st; headers = hs || {}; },
    end(body) {
      upgrades.delete(id);
      const b = body == null ? Buffer.alloc(0) : Buffer.isBuffer(body) ? body : Buffer.from(String(body));
      let head = `HTTP/1.1 ${status} ${http.STATUS_CODES[status] || ''}\r\n`;
      for (const [k, v] of Object.entries(headers)) if (k.toLowerCase() !== 'content-length') head += `${k}: ${v}\r\n`;
      sock.end(Buffer.concat([Buffer.from(head + `content-length: ${b.length}\r\nconnection: close\r\n\r\n`), b]));
    },
  };
}
server.on('upgrade', (req, sock, head) => {
  const id = ++nextId;
  upgrades.set(id, { req, sock, head }); responses.set(id, rawResponse(id, sock));
  sock.on('error', () => {});
  send({ t: 'http', id, method: req.method, url: req.url, href: `http://${req.headers.host}${req.url}`, headers: req.headers, body: '',
         remote: req.socket.remoteAddress });
});
function wsFrame(op, payload) {                                  // a server frame: FIN, unmasked
  const n = payload.length, h = n < 126 ? Buffer.from([0x80 | op, n]) : n < 65536 ? Buffer.from([0x80 | op, 126, n >> 8, n & 255])
    : Buffer.concat([Buffer.from([0x80 | op, 127]), (() => { const b = Buffer.alloc(8); b.writeBigUInt64BE(BigInt(n)); return b; })()]);
  return Buffer.concat([h, payload]);
}
function wsData(sid, data) {                                     // a client's frames (masked): messages and control frames
  const s = sockets.get(sid); if (!s) return;
  s.buf = Buffer.concat([s.buf, data]);
  for (;;) {
    const b = s.buf; if (b.length < 2) return;
    const fin = b[0] & 0x80, op = b[0] & 15, masked = b[1] & 0x80; let len = b[1] & 127, o = 2;
    if (len === 126) { if (b.length < 4) return; len = b.readUInt16BE(2); o = 4; }
    else if (len === 127) { if (b.length < 10) return; len = Number(b.readBigUInt64BE(2)); o = 10; }
    const mask = masked ? b.subarray(o, o + 4) : null; if (masked) o += 4;
    if (b.length < o + len) return;
    const p = Buffer.from(b.subarray(o, o + len)); if (mask) for (let i = 0; i < p.length; i++) p[i] ^= mask[i & 3];
    s.buf = b.subarray(o + len);
    if (op === 8) {                                              // close: echoed, the socket ended; ws-close follows its 'close'
      s.code = p.length >= 2 ? p.readUInt16BE(0) : 1005; s.reason = p.length > 2 ? p.subarray(2).toString('utf8') : '';
      if (!s.closing) { s.closing = true; s.sock.write(wsFrame(8, p.subarray(0, 2))); }
      s.sock.end(); return;
    }
    if (op === 9) { s.sock.write(wsFrame(10, p)); continue; }   // ping: pong
    if (op === 10) continue;
    if (op === 1 || op === 2) s.parts = { op, chunks: [p] }; else if (op === 0 && s.parts) s.parts.chunks.push(p); else continue;
    if (fin) {
      const all = Buffer.concat(s.parts.chunks), text = s.parts.op === 1; s.parts = null;
      send(text ? { t: 'ws-message', socket: sid, text: all.toString('utf8') } : { t: 'ws-message', socket: sid, b64: all.toString('base64') });
    }
  }
}

const ops = {
  random: { bytes: (rid, n) => answer(rid, crypto.randomBytes(Math.max(0, Number(n) || 0)).toString('hex')) },
  ws: {
    accept: (rid, id, tags) => {
      const u = upgrades.get(id);
      if (!u) return fail(rid, `ws accept: no upgrade request ${id} is waiting`);
      const key = u.req.headers['sec-websocket-key'];
      if ((u.req.headers.upgrade || '').toLowerCase() !== 'websocket' || !key) return fail(rid, 'ws accept: the request is not a WebSocket upgrade');
      upgrades.delete(id); responses.delete(id);
      u.sock.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ' +
                   crypto.createHash('sha1').update(key.trim() + WS_GUID).digest('base64') + '\r\n\r\n');
      const sid = crypto.randomUUID(), s = { sock: u.sock, tags: new Set((tags || []).map(String)), buf: Buffer.alloc(0), parts: null, closing: false };
      sockets.set(sid, s);
      u.sock.on('data', (d) => wsData(sid, d));
      u.sock.on('close', () => { if (sockets.delete(sid)) send({ t: 'ws-close', socket: sid, code: s.code ?? 1006, reason: s.reason ?? '' }); });
      answer(rid, sid);
      if (u.head && u.head.length) wsData(sid, u.head);
    },
    send: (rid, sid, text) => { const s = sockets.get(sid); if (s && !s.closing) s.sock.write(wsFrame(1, Buffer.from(String(text)))); answer(rid, !!(s && !s.closing)); },
    'send-tag': (rid, tag, text) => {
      let n = 0; const f = wsFrame(1, Buffer.from(String(text)));
      for (const s of sockets.values()) if (!s.closing && s.tags.has(String(tag))) { s.sock.write(f); n++; }
      answer(rid, n);
    },
    close: (rid, sid, code, reason) => {
      const s = sockets.get(sid);
      if (s && !s.closing) {
        s.closing = true; const r = Buffer.from(String(reason ?? '')), p = Buffer.alloc(2 + r.length);
        p.writeUInt16BE(code ?? 1000, 0); r.copy(p, 2); s.sock.write(wsFrame(8, p)); s.code = code ?? 1000; s.reason = String(reason ?? '');
        setTimeout(() => s.sock.end(), 1000).unref();
      }
      answer(rid, !!s);
    },
  },
  http: {
    respond: (rid, id, status, headers, body, b64) => {
      const res = responses.get(id); if (!res) return;
      responses.delete(id);
      res.writeHead(status, headers || {});
      res.end(b64 != null ? Buffer.from(b64, 'base64') : body);
    },
  },
  fetch: {
    // enc "bytes": the body's bytes as the answer's tail ("body" null); benc "bytes": the request body is the frame's
    // tail (the op's last argument); "b64" either way: base64 text, as before
    get: (rid, url, method, headers, body, enc, _cf, benc, tail) => {
      fetch(url, { method, headers, body: benc === 'bytes' ? tail : body == null ? undefined : benc === 'b64' ? Buffer.from(body, 'base64') : body })
        .then(async (r) => {
          const h = Object.fromEntries(r.headers);
          if (enc === 'bytes') return answerTail(rid, { status: r.status, headers: h, body: null }, new Uint8Array(await r.arrayBuffer()));
          answer(rid, { status: r.status, headers: h,
                        body: enc === 'b64' ? Buffer.from(await r.arrayBuffer()).toString('base64') : await r.text() });
        }, (e) => fail(rid, e));
    },
  },
  // `timer count`: the waits answered so far (L15 C24 — the drivers' proof that the loop's waits went through this op)
  timer: { wait: (rid, ms) => { setTimeout(() => { timerWaits++; answer(rid, true); }, ms); },
           count: (rid) => answer(rid, timerWaits) },
};
// a frame's tail, when it has one, is its op's last argument
function dispatch([rid, family, verb, ...args], tail) {
  const f = ops[family] && ops[family][verb];
  if (!f) { fail(rid, `no op ${family}/${verb}`); return; }
  try { if (tail) f(rid, ...args, tail); else f(rid, ...args); } catch (e) { fail(rid, e); }
}

// the program's stdout: frames to dispatch, every other byte through. A frame `ESC _ vshost SP #<n> SP <json> ESC \`
// has a TAIL: the n bytes after its end are its op's binary argument (vs.host THE WIRE), taken by count
const OPEN = Buffer.from('\x1b_vshost '), CLOSE = Buffer.from('\x1b\\');
let buf = Buffer.alloc(0), held = null;                         // held: [op, n] — a frame whose tail is still coming
function take(bytes) {
  buf = Buffer.concat([buf, bytes]);
  for (;;) {
    if (held) {
      if (buf.length < held[1]) return;
      const [op, n] = held, tail = new Uint8Array(buf.subarray(0, n)); held = null; buf = buf.subarray(n);
      dispatch(op, tail); continue;
    }
    const i = buf.indexOf(OPEN);
    if (i < 0) {                                                 // keep a tail that could start an opener
      let keep = 0;
      for (let k = Math.min(OPEN.length - 1, buf.length); k > 0; k--) if (OPEN.subarray(0, k).equals(buf.subarray(buf.length - k))) { keep = k; break; }
      if (buf.length > keep) process.stdout.write(buf.subarray(0, buf.length - keep));
      buf = buf.subarray(buf.length - keep); return;
    }
    if (i > 0) process.stdout.write(buf.subarray(0, i));
    const j = buf.indexOf(CLOSE, i + OPEN.length);
    if (j < 0) { buf = buf.subarray(i); return; }
    const text = buf.subarray(i + OPEN.length, j).toString('utf8'); buf = buf.subarray(j + CLOSE.length);
    const m = /^#(\d+) /.exec(text);
    let op; try { op = JSON.parse(m ? text.slice(m[0].length) : text); } catch (e) { process.stderr.write(`vs-serve-node: bad vshost frame: ${e}\n`); continue; }
    if (m) held = [op, Number(m[1])]; else dispatch(op);
  }
}

const w = new Worker(new URL('./worker.mjs', import.meta.url),
  { workerData: { prog, sab, env, tty0: false, bridge: true }, resourceLimits: { stackSizeMb: 64 } });
w.on('message', take);
w.on('error', (e) => { console.error('vs-serve-node:', e); process.exit(70); });
w.on('exit', (code) => { server.close(); process.exit(code); });
process.on('SIGTERM', () => process.exit(143));
server.listen(port, '127.0.0.1', () => process.stderr.write(`vs-serve-node: listening on http://127.0.0.1:${server.address().port}\n`));
