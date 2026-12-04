#!/usr/bin/env -S node --no-warnings
// vs-serve-node — the Node host of the vs.host bridge (L18 C3/C4; vs/src/vs/host.vs is the program's side).
//   vs/term/hosts/node/vs-serve-node.mjs [--port N] [--env NAME=VALUE]… <program.wasm>
// The program is the unchanged linked module, run by worker.mjs (bridge mode: its stdout comes here, its stdin is a
// ring this thread fills). This thread owns the platform: a node:http server whose every request becomes an `http`
// event on the program's fd 0, and the platform calls the program asks for as frames on its stdout —
//   ESC _ vshost SP <json [rid-or-null, family, verb, arg …]> ESC \
// — `http respond`, `fetch get`, `timer wait`. Other stdout bytes pass through. Nothing is decided here: a request is
// delivered whole, an op is one platform call, its answer the call's result. JavaScript because Node runs only JS and
// wasm (2026-10-12: "For node, we can use JS").
import { Worker } from 'node:worker_threads';
import http from 'node:http';
const argv = process.argv.slice(2), env = { VS_HOST: 'node', VS_HOST_OPS: 'http,fetch,timer' };
let port = 0, prog = null;
for (let i = 0; i < argv.length; i++) {
  if (argv[i] === '--port') port = Number(argv[++i]);
  else if (argv[i] === '--env') { const [k, ...v] = argv[++i].split('='); env[k] = v.join('='); }
  else prog = argv[i];
}
if (!prog) { process.stderr.write('usage: vs-serve-node.mjs [--port N] [--env NAME=VALUE]… <program.wasm>\n'); process.exit(2); }

const SIZE = 1 << 20, sab = new SharedArrayBuffer(16 + SIZE);   // ctl: [0] bytes written, [1] bytes read, [2] input closed
const ctl = new Int32Array(sab, 0, 4), ring = new Uint8Array(sab, 16);
const pending = [];                                              // encoded lines waiting for room in the ring
function pump() {
  while (pending.length) {
    const b = pending[0], wi = Atomics.load(ctl, 0);
    if (((wi - Atomics.load(ctl, 1)) | 0) + b.length > SIZE) { setTimeout(pump, 2); return; }   // the guest reads it
    for (let i = 0; i < b.length; i++) ring[(wi + i) % SIZE] = b[i];
    Atomics.store(ctl, 0, (wi + b.length) | 0); Atomics.notify(ctl, 0); pending.shift();
  }
}
const send = (m) => { pending.push(Buffer.from(JSON.stringify(m) + '\n')); if (pending.length === 1) pump(); };
const answer = (rid, v) => rid != null && send({ t: 'ans', r: rid, v });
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

const ops = {
  http: {
    respond: (rid, id, status, headers, body, b64) => {
      const res = responses.get(id); if (!res) return;
      responses.delete(id);
      res.writeHead(status, headers || {});
      res.end(b64 != null ? Buffer.from(b64, 'base64') : body);
    },
  },
  fetch: {
    get: (rid, url, method, headers, body, enc, _cf, benc) => {
      fetch(url, { method, headers, body: body == null ? undefined : benc === 'b64' ? Buffer.from(body, 'base64') : body })
        .then(async (r) => answer(rid, { status: r.status, headers: Object.fromEntries(r.headers),
                                         body: enc === 'b64' ? Buffer.from(await r.arrayBuffer()).toString('base64') : await r.text() }),
              (e) => fail(rid, e));
    },
  },
  // `timer count`: the waits answered so far (L15 C24 — the drivers' proof that the loop's waits went through this op)
  timer: { wait: (rid, ms) => { setTimeout(() => { timerWaits++; answer(rid, true); }, ms); },
           count: (rid) => answer(rid, timerWaits) },
};
function dispatch([rid, family, verb, ...args]) {
  const f = ops[family] && ops[family][verb];
  if (!f) { fail(rid, `no op ${family}/${verb}`); return; }
  try { f(rid, ...args); } catch (e) { fail(rid, e); }
}

// the program's stdout: frames to dispatch, every other byte through
const OPEN = Buffer.from('\x1b_vshost '), CLOSE = Buffer.from('\x1b\\');
let buf = Buffer.alloc(0);
function take(bytes) {
  buf = Buffer.concat([buf, bytes]);
  for (;;) {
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
    try { dispatch(JSON.parse(text)); } catch (e) { process.stderr.write(`vs-serve-node: bad vshost frame: ${e}\n`); }
  }
}

const w = new Worker(new URL('./worker.mjs', import.meta.url),
  { workerData: { prog, sab, env, tty0: false, bridge: true }, resourceLimits: { stackSizeMb: 64 } });
w.on('message', take);
w.on('error', (e) => { console.error('vs-serve-node:', e); process.exit(70); });
w.on('exit', (code) => { server.close(); process.exit(code); });
process.on('SIGTERM', () => process.exit(143));
server.listen(port, '127.0.0.1', () => process.stderr.write(`vs-serve-node: listening on http://127.0.0.1:${server.address().port}\n`));
