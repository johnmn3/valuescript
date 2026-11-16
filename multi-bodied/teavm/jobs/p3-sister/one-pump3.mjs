// Phase 2 ONE-PUMP harness (Lane E2 step 5; plan S2 P3, TOPOLOGY D-T1).
//
//   node --experimental-wasm-exnref one-pump.mjs <classes.wasm> <work-root>
//
// Topology: ONE shared WebAssembly.Memory. The SISTER body (the TeaVM
// image's "sister"/"sister-contend" roles) is loaded ONCE on this main
// thread (Lane B's L1: the load path is single-instance per process)
// and is driven only by this pump: exports.main is invoked for the
// boot turn and then for one serve turn at a time, and ONLY when no
// fiber of the sister is suspended — a suspension is exactly a live
// entry in the pump-owned teavmAsync offer queue, which replaces the
// runtime glue's setTimeout drain (the c10 run-park.mjs shape, with
// the drain made explicit so the pump owns every resume). The PEER
// body runs process-shaped in a Worker on the same Memory (the
// two-Worker arm's composition for the peer side, unchanged).
//
// Rows printed: EXCHANGE (cid/var/callback values via call-async +
// await), PEER-CALL-MEDIAN-MS beside the sister-turn accounting,
// EVJ1 ENGAGED (host.mjs's own journal-magic walk), CLAIM-WAIT (host
// i32_wait counters, both sides), CONTENTION (600 at quiescence),
// SNAPSHOT-JOIN, LOOPS (pump turns / main invocations / SISTER-TURN
// lines — the one-thread shape's loop count is this pump's, and it
// must be 1 scheduler for the sister), SLEEP-INTERLEAVE (what the
// pump did while a sister fiber was parked: iterations, 5 ms
// heartbeats, peer progress; in the desync form no park exists and
// the row says so — the discriminator Lane B's min4 could not show).
import fs from 'node:fs';
import path from 'node:path';
import { Worker } from 'node:worker_threads';
import { createRequire } from 'node:module';
import { bindRegion } from './eve-region-imports.mjs';
import { bindProcess } from './eve-process-imports.mjs';
import { table } from './region-table.mjs';

const require = createRequire(import.meta.url);
const wasm = path.resolve(process.argv[2]);
const runtime = path.join(path.dirname(wasm), 'wasm-gc-runtime.js');
const root = path.resolve(process.argv[3]);
const PAGES = Number(process.env.BODY_PAGES || 20480);
const LEASH_MS = Number(process.env.LEASH_MS || 240000);
const say = (...xs) => process.stdout.write(xs.join(' ') + '\n');
const sleep0 = () => new Promise((r) => setTimeout(r, 0));

require(runtime); // sets globalThis.TeaVM (worker.mjs's load shape)

async function regionMemory() {
  const memory = new WebAssembly.Memory({ initial: PAGES, maximum: PAGES, shared: true });
  new DataView(memory.buffer).setInt32(0, 0x32564545, true);
  return memory;
}

function edn(role, me, peer, extra) {
  return '{:dir "mb" :body ' + me + ' :peer ' + peer + ' :role "' + role + '" :tag ' +
    (me === ':a' ? '7' : '42') + (extra || '') + '}';
}

// ---- the sister session on this thread, under the pump ----
async function sisterSession(memory, snapDir, bodyText) {
  const lines = [];
  let claimWait = 0;
  let offersMade = 0;
  const region = bindRegion(memory.buffer, snapDir, memory, bodyText);
  const proc = bindProcess();
  let nextId = 1;
  const offers = new Map();
  // The Eve SAB hosting layer starts a background poll fiber during
  // hosting install (it parks exactly once during the boot turn,
  // measured: OFFER #1 dt=0, before OPENED-MS). Its loop polls a
  // region word without yielding, so if the glue ever resumes it on
  // this thread it spins synchronously forever — in the two-Worker
  // proofs it never ran at all (the serve/call mains never yield),
  // which is the evidence that the exchange does not depend on it.
  // The pump therefore HOLDS offers made during the boot turn for
  // the whole session and reports them; the fiber stays parked.
  // The product fix belongs to the hosting layer (its poll must
  // park on a real wait) and is named in the lane record.
  let booting = true;
  const held = [];
  const st = { pending: false, error: null };
  const teavm = await globalThis.TeaVM.wasmGC.load(wasm, {
    installImports(importObj) {
      region.install(importObj);
      proc.install(importObj);
      const w = importObj['eve.region'].i32_wait;
      importObj['eve.region'].i32_wait = (off, exp, t) => { claimWait++; return w(off, exp, t); };
      importObj.teavmAsync = {
        offer(instance, fn, time) {
          const id = nextId++;
          offersMade++;
          if (booting) { held.push({ id, instance, fn, due: time }); return id; }
          offers.set(id, { instance, fn, due: time });
          return id;
        },
        kill(id) { offers.delete(id); return 0; },
      };
    },
  });
  const origLog = console.log;
  console.log = (...xs) => { lines.push(xs.join(' ')); };
  let hb = 0;
  const hbTimer = setInterval(() => { hb++; }, 5);
  const S = {
    lines, offers, st, teavm,
    turns: 0, resumes: 0, iterations: 0, windows: [],
    get claimWait() { return claimWait; },
    get offersMade() { return offersMade; },
    get held() { return held.length; },
    get hb() { return hb; },
    callMain() {
      S.turns++;
      st.pending = true;
      let p;
      try { p = teavm.exports.main([]); } catch (e) { st.pending = false; st.error = e; booting = false; return; }
      Promise.resolve(p).then(() => { st.pending = false; booting = false; },
        (e) => { st.pending = false; st.error = e; booting = false; });
    },
    restore() { console.log = origLog; clearInterval(hbTimer); },
  };
  return S;
}

// Drive the sister until isDone() or the leash. Returns true on done.
// The pump's order per iteration: run the earliest due offer; else, if
// no fiber is suspended and the sister still wants turns, one main
// invocation (one serve turn); else yield a macrotask so timers,
// heartbeats and the peer's Worker all progress.
async function pump(S, isDone, wantsTurns) {
  const t0 = Date.now();
  let win = null;
  const closeWin = () => {
    if (win) {
      S.windows.push({ iterations: S.iterations - win.iter, heartbeats: S.hb - win.hb, resumes: S.resumes - win.res });
      win = null;
    }
  };
  while (!isDone()) {
    S.iterations++;
    if (S.st.error) { closeWin(); throw S.st.error; }
    if (Date.now() - t0 > LEASH_MS) {
      say('PUMP-TIMEOUT iterations=' + S.iterations, 'turns=' + S.turns, 'resumes=' + S.resumes,
        'offers-live=' + S.offers.size, 'pending=' + S.st.pending);
      closeWin();
      return false;
    }
    let due = null;
    for (const [id, o] of S.offers) if (!due || o.due < due.o.due) due = { id, o };
    if (due && due.o.due <= Date.now()) {
      S.offers.delete(due.id);
      S.resumes++;
      due.o.fn(due.o.instance);
      await sleep0();
      if (!S.st.pending) closeWin();
      continue;
    }
    if (!S.st.pending && S.offers.size === 0 && wantsTurns()) {
      S.callMain();
      await sleep0();
      if (S.st.pending && S.offers.size > 0 && !win) win = { iter: S.iterations, hb: S.hb, res: S.resumes };
      if (!S.st.pending) closeWin();
      continue;
    }
    await sleep0();
  }
  closeWin();
  return true;
}

// ---- the peer body in a Worker (host.mjs spawn shape) ----
function spawnPeer(memory, snapDir, bodyText) {
  const lines = [];
  let settled = false;
  let resolveDone;
  const done = new Promise((r) => { resolveDone = r; });
  const w = new Worker(new URL('./peer-worker.mjs', import.meta.url), {
    workerData: { wasm, runtime, memory, snap: snapDir, args: [], bodyText },
  });
  const finish = () => {
    if (settled) return;
    settled = true;
    w.terminate();
    resolveDone(lines);
  };
  w.on('message', (m) => {
    if (m.kind === 'out') {
      lines.push(m.text);
      if (/(^| )DONE$/.test(m.text)) finish();
    }
  });
  w.on('error', (e) => { lines.push('FAIL ' + (e && e.stack ? e.stack : e)); finish(); });
  w.on('exit', () => finish());
  return { done, lines, isSettled: () => settled };
}

const has = (lines, re) => lines.some((l) => re.test(l));
const grab = (lines, re) => {
  for (const l of lines) { const m = l.match(re); if (m) return m[1]; }
  return null;
};
const digestsOf = (lines) => grab(lines, /DIGESTS=\s*(.+)$/);
const valueOf = (lines) => grab(lines, /VALUE=\s*(.+)$/);

function evj1Check(dir) {
  const journals = [];
  const walk = (d) => {
    for (const n of fs.readdirSync(d)) {
      const p = path.join(d, n);
      if (fs.statSync(p).isDirectory()) walk(p);
      else if (n.endsWith('.journal')) journals.push(p);
    }
  };
  const mb = path.join(dir, 'mb');
  if (fs.existsSync(mb)) walk(mb);
  let magic = 0;
  for (const p of journals) {
    const b = fs.readFileSync(p);
    if (b.length >= 4 && b[0] === 0x45 && b[1] === 0x56 && b[2] === 0x4a && b[3] === 0x31) magic++;
  }
  return { files: journals.length, magic };
}

// ================= EXCHANGE =================
async function exchange() {
  const dir = path.join(root, 'exchange');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  process.chdir(dir);
  const memory = await regionMemory();
  const S = await sisterSession(memory, dir, edn('sister', ':a', ':b', ' :expect 30'));
  const peer = spawnPeer(memory, dir, edn('peer-async', ':b', ':a'));
  const sisterDone = () => has(S.lines, /SISTER-DONE/);
  const ok = await pump(S, () => sisterDone() && peer.isSettled(), () => !sisterDone());
  S.restore();
  const pl = peer.lines;
  const call1 = grab(pl, /PEER-CALL1=\s*(\S+)/);
  const call2 = grab(pl, /PEER-CALL2=\s*(\{.*\})/);
  const callback = grab(pl, /PEER-CALLBACK=\s*(\{.*\})/);
  const median = grab(pl, /PEER-CALL-MEDIAN-MS=\s*(\S+)/);
  const sd = digestsOf(S.lines);
  const pd = digestsOf(pl);
  const peerClaim = grab(pl, /PEER-CLAIM-WAIT\s+(\d+)/);
  say('EXCHANGE-ASYNC', ok && call1 === '42' && !!call2 && !!callback ? 'PASS' : 'FAIL',
    'CALL1=' + call1, 'CALL2=' + call2, 'CALLBACK=' + callback);
  say('DIGESTS', sd && sd === pd ? 'EQUAL' : 'DIFFER', 'sister=' + sd, 'peer=' + pd);
  const ev = evj1Check(dir);
  say('EVJ1', ev.magic > 0 ? 'ENGAGED' : 'ABSENT', 'files=' + ev.files, 'magic=' + ev.magic);
  say('CLAIM-WAIT', String(S.claimWait + Number(peerClaim || 0)), 'sister=' + S.claimWait, 'peer=' + (peerClaim || '?'));
  say('CALL-COST', 'PEER-CALL-MEDIAN-MS=' + median, 'PEER-CALL1-MS=' + grab(pl, /PEER-CALL1-MS=\s*(\S+)/));
  const turnLines = S.lines.filter((l) => /SISTER-TURN/.test(l)).length;
  say('LOOPS', 'PUMP-TURNS=' + S.turns, 'SISTER-TURN-LINES=' + turnLines,
    'PUMP-ITERATIONS=' + S.iterations, 'RESUMES=' + S.resumes, 'OFFERS=' + S.offersMade,
    'HELD-BACKGROUND-OFFERS=' + S.held);
  if (S.windows.length > 0) {
    const w0 = S.windows[0];
    say('SLEEP-INTERLEAVE', 'PARK-WINDOWS=' + S.windows.length,
      'first: iterations=' + w0.iterations, 'heartbeats=' + w0.heartbeats, 'resumes=' + w0.resumes);
  } else {
    say('SLEEP-INTERLEAVE', 'PARK-WINDOWS=0 (no park in this image form; the sister-pump sleep completed in-fiber)');
  }
  say('SISTER-LINES', JSON.stringify(S.lines.filter((l) => /SISTER|VALUE/.test(l))));
  return ok && call1 === '42' && sd === pd && ev.magic > 0;
}

// ================= CONTENTION + SNAPSHOT-JOIN =================
async function contention() {
  const dir = path.join(root, 'contend');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  process.chdir(dir);
  const memory = await regionMemory();
  const S = await sisterSession(memory, dir, edn('sister-contend', ':a', ':b'));
  const peer = spawnPeer(memory, dir, edn('peer-contend', ':b', ':a'));
  const sisterDone = () => has(S.lines, /SISTER-DONE/);
  const ok = await pump(S, () => sisterDone() && peer.isSettled(), () => !sisterDone());
  S.restore();
  const pl = peer.lines;
  const sn = grab(S.lines, /\bN=\s*(\d+)/);
  const pn = grab(pl, /\bN=\s*(\d+)/);
  const sd = digestsOf(S.lines);
  const pd = digestsOf(pl);
  const peerClaim = grab(pl, /PEER-CLAIM-WAIT\s+(\d+)/);
  say('CONTENTION', ok && sn === '600' && pn === '600' ? 'PASS' : 'FAIL',
    'sister-N=' + sn, 'peer-N=' + pn, 'of 600');
  say('CONTENTION-DIGESTS', sd && sd === pd ? 'EQUAL' : 'DIFFER');
  say('CONTENTION-CLAIM-WAIT', String(S.claimWait + Number(peerClaim || 0)),
    'sister=' + S.claimWait, 'peer=' + (peerClaim || '?'));
  say('CONTENTION-LOOPS', 'PUMP-TURNS=' + S.turns, 'RESUMES=' + S.resumes,
    'HELD-BACKGROUND-OFFERS=' + S.held);
  // snapshot-join: force this region to the phase dir, load it into a
  // fresh Memory, and have a read body join it (host.mjs's pattern).
  const reserveFor = () => 0;
  table(memory.buffer, { reserveFor }).force(dir);
  const joined = await regionMemory();
  table(joined.buffer, { reserveFor }).load(dir);
  const join = spawnPeer(joined, dir, edn('read', ':a', ':b'));
  const jl = await join.done;
  const jn = grab(jl, /:n\s+(\d+)/);
  const jd = digestsOf(jl);
  say('SNAPSHOT-JOIN', jn === '600' ? 'PASS' : 'FAIL', 'N=' + jn,
    'DIGESTS=' + (jd && jd === sd ? 'EQUAL' : 'DIFFER'));
  return ok && sn === '600' && jn === '600';
}

// ================= PHASE 3: THE SISTER SERVICE OVER THE PUMP ===
// The deferred-boot shape (S3/S4's lazy model at protocol level):
// the sister session is loaded but NOT booted; the peer runs its
// shimmed-only lib first (the host must observe zero sister
// turns, no SISTER-READY); the peer's first escalation prints
// WAKE-SISTER, and only then does the host boot the sister and
// pump it. peer-sister posts 18 service requests when every arm
// completes (the widened image); on the narrow image the
// java.util arms answer named errors and the run continues.
async function sisterPhase() {
  const dir = path.join(root, 'sister');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  process.chdir(dir);
  const memory = await regionMemory();
  const S = await sisterSession(memory, dir, edn('sister', ':a', ':b', ' :expect ' + (process.env.P3_EXPECT || 18)));
  const peer = spawnPeer(memory, dir, edn('peer-sister', ':b', ':a'));
  let woke = false;
  let turnsBeforeWake = null;
  let ok = false;
  const t0 = Date.now();
  while (Date.now() - t0 < 240000) {
    if (!woke && peer.lines.some((l) => /WAKE-SISTER/.test(l))) {
      woke = true;
      turnsBeforeWake = S.turns;
      await S.callMain();
      ok = await pump(S, () => has(S.lines, /SISTER-DONE/) && peer.isSettled(),
        () => !has(S.lines, /SISTER-DONE/));
      break;
    }
    if (peer.isSettled()) break;
    await new Promise((r) => setTimeout(r, 5));
  }
  S.restore();
  const pl = peer.lines;
  const libA = grab(pl, /PEER-LIB-A=\s*(.*)/);
  const libAEsc = grab(pl, /PEER-LIB-A=.*ESCALATIONS=\s*(\d+)/);
  say('P3-WAKE', woke ? 'AT-ESCALATION' : 'NEVER',
    'TURNS-BEFORE-WAKE=' + turnsBeforeWake,
    'READY-BEFORE-WAKE=' + (turnsBeforeWake === 0 ? 'no' : '?'));
  say('P3-LIB-A', libA && libAEsc === '0' ? 'PASS' : 'FAIL', libA);
  say('P3-LIB-B', grab(pl, /PEER-\s*LIB-B\s*=\s*(.*)/) || 'absent');
  say('P3-ARRAYLIST', grab(pl, /PEER-\s*ARRAYLIST\s*=\s*(.*)/) || 'absent');
  say('P3-STRINGBUILDER', grab(pl, /PEER-\s*STRINGBUILDER\s*=\s*(.*)/) || 'absent');
  say('P3-UUID', grab(pl, /PEER-\s*UUID\s*=\s*(.*)/) || 'absent');
  say('P3-CENSUS', grab(pl, /PEER-\s*CENSUS\s*=\s*(.*)/) || 'absent');
  say('P3-REFUSAL', grab(pl, /PEER-\s*REFUSAL\s*=\s*(.*)/) || 'absent');
  say('P3-RELEASE-STALE', grab(pl, /PEER-\s*RELEASE-STALE\s*=\s*(.*)/) || 'absent');
  say('P3-DONE', grab(pl, /PEER-SISTER-DONE\s*(.*)/) || 'absent');
  const sd = digestsOf(S.lines);
  const pd = digestsOf(pl);
  say('P3-DIGESTS', sd && sd === pd ? 'EQUAL' : 'DIFFER', 'sister=' + sd, 'peer=' + pd);
  const ev = evj1Check(dir);
  say('P3-EVJ1', ev.magic > 0 ? 'ENGAGED' : 'ABSENT', 'files=' + ev.files, 'magic=' + ev.magic);
  const peerClaim = grab(pl, /PEER-CLAIM-WAIT\s+(\d+)/);
  say('P3-CLAIM-WAIT', String(S.claimWait + Number(peerClaim || 0)),
    'sister=' + S.claimWait, 'peer=' + (peerClaim || '?'));
  say('P3-LOOPS', 'PUMP-TURNS=' + S.turns, 'RESUMES=' + S.resumes,
    'HELD-BACKGROUND-OFFERS=' + S.held);
  return ok && woke && turnsBeforeWake === 0 && sd === pd && ev.magic > 0;
}

let allOk = true;
try {
  allOk = (await exchange()) && allOk;
} catch (e) {
  say('EXCHANGE-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e));
  allOk = false;
}
try {
  allOk = (await sisterPhase()) && allOk;
} catch (e) {
  say('SISTER-PHASE-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e));
  allOk = false;
}
try {
  allOk = (await contention()) && allOk;
} catch (e) {
  say('CONTENTION-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e));
  allOk = false;
}
say('ONE-PUMP', allOk ? 'PASS' : 'FAIL');
process.exit(allOk ? 0 : 1);
