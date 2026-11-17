// Phase 4 ONE-PUMP harness (Lane P; extends Lane L's one-pump3 —
// the Phase 2/3 driver — with the LAZY SISTER: IMPL-PLAN Phase 4,
// slice S4 §2). Exchange + contention phases are one-pump3's,
// unchanged (regression). The sister phase is rebuilt around the
// L-1 state atom:
//
//   node --experimental-wasm-exnref one-pump4.mjs <classes.wasm> <work-root> [phase...]
//   phases: exchange | lazy | lazyfail | contention   (default: all)
//
// LAZY MODEL (S4 §2.2–§2.5, as proven in miniature by lazy-mini):
// one seat atom {:status :unloaded|:loading|:resident|:failed,
// :attempt, :error, :manifest}; transitions happen only on pump
// turns and are traced with turn stamps. NOTHING is instantiated
// at harness start (Phase 3 loaded P1 eagerly inside its session;
// here even TeaVM.wasmGC.load waits for the first sister-targeted
// request). The peer's requests are posted to the inbox Eve atom
// before the sister exists (bodies' shape) and queue during
// :loading on the ordinary ticket. The load runs as pump work:
// P1 (wasmGC.load, timed) -> manifest check (L-3b: the pinned
// hashes vs the load's manifest; mismatch refuses BY NAME before
// the boot turn is spent) -> P2–P4 (the entry turn: hosting +
// mailbox join, timed to SISTER-READY). Failure: the half-instance
// is discarded whole, the seat goes :failed with the error
// retained in the load-failed shape; the next wake retries.
// CONTAINMENT (Phase 3, kept verbatim): offers made during the
// boot turn are HELD for the whole session (the Eve SAB poll
// fiber's spin is contained by the pump owning every resume).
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
// Phase 4: session CREATION no longer loads the module. load()
// performs P1 (TeaVM.wasmGC.load) when the lazy seat schedules it;
// boot() is the first exports.main turn (P2–P4). Callers that want
// the Phase-3 eager shape (exchange/contention) call load() first.
async function sisterSession(memory, snapDir, bodyText) {
  const lines = [];
  let claimWait = 0;
  let offersMade = 0;
  const region = bindRegion(memory.buffer, snapDir, memory, bodyText);
  const proc = bindProcess();
  let nextId = 1;
  const offers = new Map();
  let teavmRef = null;
  let p1Ms = null;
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
  const origLog = console.log;
  console.log = (...xs) => {
    const text = xs.join(' ');
    lines.push(text);
    if (/SISTER-READY/.test(text) && !S.readyAt) S.readyAt = Date.now();
  };
  let hb = 0;
  const hbTimer = setInterval(() => { hb++; }, 5);
  const S = {
    lines, offers, st,
    turns: 0, resumes: 0, iterations: 0, windows: [],
    get teavm() { return teavmRef; },
    get claimWait() { return claimWait; },
    get offersMade() { return offersMade; },
    get held() { return held.length; },
    get hb() { return hb; },
    get p1Ms() { return p1Ms; },
    // P1: instantiate the module. A pump-scheduled step in the lazy
    // phases; called directly at session start by the eager phases.
    async load() {
      if (teavmRef) return teavmRef;
      const t = Date.now();
      teavmRef = await globalThis.TeaVM.wasmGC.load(wasm, {
        installImports(importObj) {
          region.install(importObj);
          proc.install(importObj);
          const w = importObj['eve.region'].i32_wait;
          importObj['eve.region'].i32_wait = (off, exp, t2) => { claimWait++; return w(off, exp, t2); };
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
      p1Ms = Date.now() - t;
      return teavmRef;
    },
    callMain() {
      S.turns++;
      st.pending = true;
      let p;
      try { p = teavmRef.exports.main([]); } catch (e) { st.pending = false; st.error = e; booting = false; return; }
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
  const at = {}; // host-arrival stamps of the peer's key lines
  const finish = () => {
    if (settled) return;
    settled = true;
    w.terminate();
    resolveDone(lines);
  };
  w.on('message', (m) => {
    if (m.kind === 'out') {
      lines.push(m.text);
      if (/WAKE-SISTER/.test(m.text) && !at.wake) at.wake = Date.now();
      if (/PEER-LIB-A=/.test(m.text) && !at.libA) at.libA = Date.now();
      if (/PEER-\s*LIB-B\s*=/.test(m.text) && !at.libB) at.libB = Date.now();
      if (/(^| )DONE$/.test(m.text)) finish();
    }
  });
  w.on('error', (e) => { lines.push('FAIL ' + (e && e.stack ? e.stack : e)); finish(); });
  w.on('exit', () => finish());
  return { done, lines, at, isSettled: () => settled, kill: finish };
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
  await S.load(); // eager phase (Phase 2/3 regression shape)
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
  await S.load(); // eager phase (Phase 2/3 regression shape)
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

// ================= PHASE 4: THE LAZY SISTER ====================
// The seat (L-1): one atom-shaped record; transitions only on pump
// turns, each traced with the phase driver's turn stamp.
function makeSeat(manifest) {
  return {
    status: ':unloaded', attempt: 0, error: null, manifest,
    trace: [], turn: 0,
    transition(to, why) {
      const from = this.status;
      this.status = to;
      this.trace.push(`turn${this.turn} ${from}->${to} (${why})`);
    },
  };
}

// The manifest the seat pins for THIS image (L-3a/L-3b shape):
// image hash + snapshot hash + adapter name. The narrow sister
// image carries no recorded-boot snapshot yet, so the snapshot
// entry names that absence; the scratch arm boots by entry (the
// source-boot arm of S4's P-D). SNAPSHOT_SHA256 env substitutes
// the produced snapshot's hash when the snapshot image runs.
async function imageManifest() {
  const { createHash } = await import('node:crypto');
  const h = createHash('sha256').update(fs.readFileSync(wasm)).digest('hex');
  return {
    image: 'sha256:' + h,
    snapshot: process.env.SNAPSHOT_SHA256 ? 'sha256:' + process.env.SNAPSHOT_SHA256 : 'none (no recorded boot in this image)',
    adapter: ':teavm',
  };
}

// Drive one lazy run against a fresh seat. opts:
//   manifestOverride — the manifest the LOAD carries (differs from
//     the seat's pin in the failure arm);
//   stopAfterLibA — observe the shimmed-only state, then stop
//     (the run is judged on that observation, not on completion).
// Returns {seat, S, peer, marks} with wall-clock marks.
async function lazyRun(dirName, opts) {
  const dir = path.join(root, dirName);
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  process.chdir(dir);
  const memory = await regionMemory();
  const seat = makeSeat(await imageManifest());
  // :expect = the peer-sister request count: 11 on the narrow arm
  // (counted in body.clj: LIB-B aborts at its CRC32 construct,
  // ARRAYLIST at its construct, UUID at randomUUID — every error
  // reply still counts as served; ESCALATIONS=11 in the run log is
  // the cross-check). Lane L's widened re-run contract: 18.
  const S = await sisterSession(memory, dir, edn('sister', ':a', ':b', ' :expect ' + (process.env.P3_EXPECT || 11)));
  const peer = spawnPeer(memory, dir, edn('peer-sister', ':b', ':a'));
  const marks = {};
  let libAState = null;
  let loadError = null;
  const t0 = Date.now();
  while (Date.now() - t0 < LEASH_MS) {
    seat.turn++;
    if (!libAState && has(peer.lines, /PEER-LIB-A=/)) {
      libAState = { status: seat.status, loadSteps: S.teavm ? 1 : 0, turns: S.turns };
      marks.libAMs = Date.now() - t0;
      if (opts.stopAfterLibA) break;
    }
    if (seat.status === ':unloaded' && has(peer.lines, /WAKE-SISTER/)) {
      // the first sister-targeted request: it is already posted to
      // the inbox atom (the peer posted before printing WAKE); the
      // CAS winner schedules the load as pump work.
      seat.transition(':loading', 'first sister-targeted request');
      seat.attempt++;
      marks.wakeMs = Date.now() - t0;
      const carried = opts.manifestOverride || seat.manifest;
      // L-3b: the loader checks the manifest before the boot turn
      // is spent; a mismatch is a load failure naming the field.
      const bad = ['image', 'snapshot', 'adapter'].find((k) => carried[k] !== seat.manifest[k]);
      if (bad) {
        loadError = {
          class: 'cohost.sister/load-failed',
          message: `manifest mismatch: ${bad} — carried ${carried[bad]} != pinned ${seat.manifest[bad]}`,
        };
        seat.error = loadError;
        seat.transition(':failed', 'manifest check (' + bad + ')');
        break; // the half-instance is discarded whole: nothing loaded
      }
      try {
        await S.load(); // P1, as pump work (the driver turn awaits it)
      } catch (e) {
        loadError = { class: 'cohost.sister/load-failed', message: 'instantiate: ' + (e && e.message ? e.message : String(e)) };
        seat.error = loadError;
        seat.transition(':failed', 'P1 threw');
        peer.kill();
        break;
      }
      marks.p1DoneMs = Date.now() - t0;
      S.callMain(); // P2–P4: the entry turn
      const ok = await pump(S, () => has(S.lines, /SISTER-DONE/) && peer.isSettled(),
        () => !has(S.lines, /SISTER-DONE/));
      if (has(S.lines, /SISTER-READY/)) seat.transition(':resident', 'P1-P4 complete');
      marks.doneMs = Date.now() - t0;
      marks.pumpOk = ok;
      break;
    }
    if (peer.isSettled()) break;
    await new Promise((r) => setTimeout(r, 5));
  }
  if (loadError) peer.kill();
  S.restore();
  return { seat, S, peer, marks, libAState, loadError };
}

function lazyRows(tag, r) {
  const pl = r.peer.lines;
  const libA = grab(pl, /PEER-LIB-A=\s*(.*)/);
  const libAEsc = grab(pl, /PEER-LIB-A=.*ESCALATIONS=\s*(\d+)/);
  say(tag + '-LIB-A', libA && libAEsc === '0' ? 'PASS' : 'FAIL', libA);
  say(tag + '-LIB-B', grab(pl, /PEER-\s*LIB-B\s*=\s*(.*)/) || 'absent');
  say(tag + '-ARRAYLIST', grab(pl, /PEER-\s*ARRAYLIST\s*=\s*(.*)/) || 'absent');
  say(tag + '-STRINGBUILDER', grab(pl, /PEER-\s*STRINGBUILDER\s*=\s*(.*)/) || 'absent');
  say(tag + '-UUID', grab(pl, /PEER-\s*UUID\s*=\s*(.*)/) || 'absent');
  say(tag + '-CENSUS', grab(pl, /PEER-\s*CENSUS\s*=\s*(.*)/) || 'absent');
  say(tag + '-REFUSAL', grab(pl, /PEER-\s*REFUSAL\s*=\s*(.*)/) || 'absent');
  say(tag + '-RELEASE-STALE', grab(pl, /PEER-\s*RELEASE-STALE\s*=\s*(.*)/) || 'absent');
  say(tag + '-DONE', grab(pl, /PEER-SISTER-DONE\s*(.*)/) || 'absent');
  const sd = digestsOf(r.S.lines);
  const pd = digestsOf(pl);
  say(tag + '-DIGESTS', sd && sd === pd ? 'EQUAL' : 'DIFFER', 'sister=' + sd, 'peer=' + pd);
  const peerClaim = grab(pl, /PEER-CLAIM-WAIT\s+(\d+)/);
  say(tag + '-CLAIM-WAIT', String(r.S.claimWait + Number(peerClaim || 0)),
    'sister=' + r.S.claimWait, 'peer=' + (peerClaim || '?'));
  say(tag + '-LOOPS', 'PUMP-TURNS=' + r.S.turns, 'RESUMES=' + r.S.resumes,
    'HELD-BACKGROUND-OFFERS=' + r.S.held);
  return { sd, pd };
}

// ---- the lazy arm (P-A cold trigger + P-B resident path) ----
async function lazyPhase() {
  const r = await lazyRun('sister', {});
  const { seat, S, marks } = r;
  say('P4-STATE-TRACE', JSON.stringify(seat.trace));
  say('P4-SHIMMED-ONLY', r.libAState && r.libAState.status === ':unloaded' && r.libAState.turns === 0
    ? 'PASS' : 'FAIL', 'state-at-lib-A=' + (r.libAState && r.libAState.status),
    'sister-turns=' + (r.libAState && r.libAState.turns), 'instantiated=' + (r.libAState && r.libAState.loadSteps));
  say('P4-WAKE', seat.attempt === 1 ? 'AT-ESCALATION' : 'NEVER', 'attempts=' + seat.attempt);
  const t0abs = (r.peer.at.wake || 0) - (marks.wakeMs || 0);
  say('P4-P1-MS', String(S.p1Ms),
    'P4-BOOT-MS', String(S.readyAt ? S.readyAt - (t0abs + marks.p1DoneMs) : '?'), '(P1-done -> SISTER-READY: entry + hosting + join)',
    'P4-FIRST-CALL-MS', String(r.peer.at.libB && r.peer.at.wake ? r.peer.at.libB - r.peer.at.wake : '?'),
    '(wake -> the peer\'s first post-wake result line; the triggering request was queued in the inbox atom during :loading and served on the resident path)');
  const rows = lazyRows('P4', r);
  const ev = evj1Check(path.join(root, 'sister'));
  say('P4-EVJ1', ev.magic > 0 ? 'ENGAGED' : 'ABSENT', 'files=' + ev.files, 'magic=' + ev.magic);
  // P-B: every service row printed AFTER SISTER-READY rode the
  // resident path — zero further load steps (attempt stays 1).
  say('P4-RESIDENT', seat.attempt === 1 && seat.status === ':resident' ? 'PASS' : 'FAIL',
    'attempts=' + seat.attempt, 'final-state=' + seat.status);
  const libAEsc = grab(r.peer.lines, /PEER-LIB-A=.*ESCALATIONS=\s*(\d+)/);
  return seat.status === ':resident' && seat.attempt === 1 && r.libAState && r.libAState.status === ':unloaded'
    && libAEsc === '0' && rows.sd && rows.sd === rows.pd && ev.magic > 0 && marks.pumpOk;
}

// ---- the killed-load arm (P-C): corrupt manifest, then retry ----
async function lazyFailPhase() {
  const pin = await imageManifest();
  const corrupt = { ...pin, snapshot: 'sha256:CORRUPTED' };
  const r1 = await lazyRun('sister-fail', { manifestOverride: corrupt });
  say('P4-FAIL-TRACE', JSON.stringify(r1.seat.trace));
  say('P4-FAIL-MANIFEST', r1.seat.status === ':failed' && r1.loadError && r1.loadError.class === 'cohost.sister/load-failed'
    ? 'PASS' : 'FAIL', JSON.stringify(r1.loadError));
  say('P4-FAIL-NO-INSTANCE', !r1.S.teavm && !has(r1.S.lines, /SISTER-READY/) ? 'PASS' : 'FAIL',
    'instantiated=' + !!r1.S.teavm, 'sister-lines=' + r1.S.lines.length);
  say('P4-FAIL-STATE', r1.seat.status, 'error-retained=' + !!r1.seat.error);
  // The waiting peer is stuck on replies that will never come (the
  // substrate's host cannot write Eve reply values; in the product
  // router the load-failed replies are synthesised into the replies
  // atom — proven in the miniature, lazy-mini PC). Terminate it and
  // retry with a fresh peer + fresh seat: retry-on-next-call.
  const r2 = await lazyRun('sister-retry', {});
  say('P4-RETRY-TRACE', JSON.stringify(r2.seat.trace));
  const rows = lazyRows('P4-RETRY', r2);
  const ev = evj1Check(path.join(root, 'sister-retry'));
  say('P4-RETRY-EVJ1', ev.magic > 0 ? 'ENGAGED' : 'ABSENT');
  return r1.seat.status === ':failed' && !r1.S.teavm
    && r2.seat.status === ':resident' && rows.sd && rows.sd === rows.pd && ev.magic > 0;
}

// ================= RUNNER =================
const PHASES = process.argv.slice(4);
const want = (p) => PHASES.length === 0 || PHASES.includes(p);
let allOk = true;
if (want('exchange')) {
  try { allOk = (await exchange()) && allOk; }
  catch (e) { say('EXCHANGE-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e)); allOk = false; }
}
if (want('lazy')) {
  try { allOk = (await lazyPhase()) && allOk; }
  catch (e) { say('LAZY-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e)); allOk = false; }
}
if (want('lazyfail')) {
  try { allOk = (await lazyFailPhase()) && allOk; }
  catch (e) { say('LAZYFAIL-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e)); allOk = false; }
}
if (want('contention')) {
  try { allOk = (await contention()) && allOk; }
  catch (e) { say('CONTENTION-THREW', e && e.stack ? String(e.stack).split('\n')[0] : String(e)); allOk = false; }
}
say('ONE-PUMP', allOk ? 'PASS' : 'FAIL');
process.exit(allOk ? 0 : 1);
