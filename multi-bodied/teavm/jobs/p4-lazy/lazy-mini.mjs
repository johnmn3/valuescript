// Phase 4 miniature — the lazy sister state machine (S4 §2.2–§2.5),
// proven as a self-contained model before any image work.
//
// Semantics under test (the plan's, verbatim):
//  - ONE atom holds the seat state: :unloaded -> :loading ->
//    :resident; :failed -> (next routed request) -> :loading.
//    No scans, no counters-as-mechanism, no journal; :attempt is a
//    value inside the atom.
//  - Transitions happen ONLY on pump turns. The router never loads
//    synchronously inside a caller's turn.
//  - A routed request is POSTED to the inbox first, then the CAS
//    :unloaded->:loading fires; only the CAS winner schedules the
//    load. Requests arriving during :loading queue on the ordinary
//    ticket — no second wait shape.
//  - Load steps P1..P4 execute as pump turns. P3 carries the
//    manifest check (L-3b): mismatch = load failure naming the
//    mismatched hash, never a silent fallback.
//  - Failure: the half-instance is discarded whole; the loader
//    synthesises {:error {:message … :class
//    "cohost.sister/load-failed"}} replies for every queued
//    sister-targeted id; state -> :failed with the error retained;
//    queued requests are NOT replayed; the next routed request
//    retries from a clean isolate.
//  - Shimmed calls never touch the state atom (Phase 3's
//    ESCALATIONS=0 boundary is also the lazy proof).
import assert from 'node:assert';

const LOAD_FAILED = 'cohost.sister/load-failed';

function makeSeat(opts) {
  const seat = {
    // the L-1 state atom (one atom beside the leg table)
    state: { status: ':unloaded', error: null, attempt: 0, manifest: null },
    entryPin: opts.entryPin,           // the leg table's pinned hashes
    inbox: [],                         // bodies' inbox atom, miniatured
    replies: new Map(),                // bodies' replies atom, miniatured
    instance: null,
    loadStepsRun: 0,
    servedCount: 0,
    trace: [],                         // state transitions, turn-stamped
    turn: 0,
    pendingLoad: null,                 // scheduled load steps (pump work)
  };
  return seat;
}

function transition(seat, to, why) {
  const from = seat.state.status;
  seat.state.status = to;
  seat.trace.push(`turn${seat.turn} ${from}->${to} (${why})`);
}

// The fake sister: P1 instantiate, P2 entry+hosting, P3 snapshot
// boot (manifest-checked), P4 mailbox join. Each step is ONE pump
// turn of work. opts.sabotage: 'manifest' | 'instantiate' | null.
function scheduleLoad(seat, opts) {
  const steps = [
    ['P1', () => {
      if (opts.sabotage === 'instantiate') throw new Error('instantiate trap: missing import eve.http');
      seat.instance = { booted: false };
    }],
    ['P2', () => { seat.instance.hosted = true; }],
    ['P3', () => {
      const m = seat.state.manifest;
      if (!m || m.snapshotHash !== seat.entryPin.snapshotHash) {
        throw new Error(`manifest mismatch: snapshot hash ${m && m.snapshotHash} != pinned ${seat.entryPin.snapshotHash}`);
      }
      seat.instance.booted = true;
    }],
    ['P4', () => { seat.instance.joined = true; }],
  ];
  seat.pendingLoad = { steps, i: 0, opts };
}

// The router (L-2): shimmed -> local answer; sister-targeted ->
// post first, CAS, ticket.
let nextId = 1;
function route(seat, req, opts) {
  if (req.shimmed) return { local: req.fn() };       // never wakes
  const id = 'req-' + (nextId++);
  seat.inbox.push({ id, req });                      // post FIRST
  if (seat.state.status === ':unloaded' || seat.state.status === ':failed') {
    // the CAS: exactly one winner schedules the load
    transition(seat, ':loading', 'first sister-targeted request ' + id);
    seat.state.attempt++;
    seat.state.error = null;
    scheduleLoad(seat, opts);
  }
  return { ticket: id };                             // the ordinary ticket
}

// One pump turn: advance a scheduled load by one step, else serve
// one inbox request if resident. Nothing else moves the machine.
function pumpTurn(seat) {
  seat.turn++;
  if (seat.pendingLoad) {
    const L = seat.pendingLoad;
    const [name, step] = L.steps[L.i];
    seat.loadStepsRun++;
    try {
      step();
    } catch (e) {
      // failure surface (S4 §2.4): discard whole, synthesise replies
      seat.instance = null;
      seat.pendingLoad = null;
      seat.state.error = { message: e.message, class: LOAD_FAILED };
      for (const { id } of seat.inbox) {
        seat.replies.set(id, { error: { message: e.message, class: LOAD_FAILED } });
      }
      seat.inbox = [];
      transition(seat, ':failed', name + ' threw');
      return;
    }
    L.i++;
    if (L.i === L.steps.length) {
      seat.pendingLoad = null;
      transition(seat, ':resident', 'P1-P4 complete');
    }
    return;
  }
  if (seat.state.status === ':resident' && seat.inbox.length > 0) {
    const { id, req } = seat.inbox.shift();
    seat.servedCount++;
    seat.replies.set(id, { value: req.fn(seat.instance) });
  }
}

// bodies await: pump until the reply lands (turn counts as budget).
function awaitReply(seat, ticket, budget = 1000) {
  let turns = 0;
  while (!seat.replies.has(ticket)) {
    if (turns++ > budget) throw new Error('ticket budget exhausted: ' + ticket);
    pumpTurn(seat);
  }
  return { reply: seat.replies.get(ticket), turns };
}

const PIN = { snapshotHash: 'sha256:good' };
let fails = 0;
const check = (name, fn) => {
  try { fn(); console.log('MINI-LAZY', name, 'PASS'); }
  catch (e) { fails++; console.log('MINI-LAZY', name, 'FAIL', e.message); }
};

// ---------- P-A: cold trigger + queue-during-loading ----------
{
  const seat = makeSeat({ entryPin: PIN });
  seat.state.manifest = { snapshotHash: 'sha256:good' };
  const opts = { sabotage: null };
  // shimmed call first: state untouched, no load scheduled
  const local = route(seat, { shimmed: true, fn: () => 'ABC' }, opts);
  check('PA-shimmed-local', () => assert.equal(local.local, 'ABC'));
  check('PA-shimmed-never-wakes', () => {
    assert.equal(seat.state.status, ':unloaded');
    assert.equal(seat.loadStepsRun, 0);
  });
  // first routed call + two more posted during :loading
  const t1 = route(seat, { fn: () => 42 }, opts).ticket;
  const t2 = route(seat, { fn: () => 43 }, opts).ticket;
  const t3 = route(seat, { fn: () => 44 }, opts).ticket;
  check('PA-single-loader', () => {
    assert.equal(seat.state.attempt, 1);
    assert.equal(seat.state.status, ':loading');
    assert.equal(seat.inbox.length, 3);          // all three queued
  });
  const r1 = awaitReply(seat, t1);
  check('PA-first-value', () => assert.equal(r1.reply.value, 42));
  check('PA-state-resident', () => assert.equal(seat.state.status, ':resident'));
  check('PA-queued-served-in-order', () => {
    assert.equal(awaitReply(seat, t2).reply.value, 43);
    assert.equal(awaitReply(seat, t3).reply.value, 44);
    assert.equal(seat.servedCount, 3);
  });
  check('PA-trace-shape', () => {
    assert.deepEqual(seat.trace.map((s) => s.split(' ').slice(1).join(' ')), [
      ':unloaded->:loading (first sister-targeted request ' + t1 + ')',
      ':loading->:resident (P1-P4 complete)',
    ]);
  });
  console.log('MINI-LAZY PA-TRACE', JSON.stringify(seat.trace));

  // ---------- P-B: resident fast path ----------
  const stepsBefore = seat.loadStepsRun;
  const t4 = route(seat, { fn: () => 45 }, opts).ticket;
  const r4 = awaitReply(seat, t4);
  check('PB-resident-value', () => assert.equal(r4.reply.value, 45));
  check('PB-no-load-work', () => {
    assert.equal(seat.loadStepsRun, stepsBefore);  // zero P1-P4 steps
    assert.equal(seat.state.attempt, 1);
    assert.equal(r4.turns, 1);                      // one serve turn
  });
}

// ---------- P-C: killed load (manifest) + retry ----------
{
  const seat = makeSeat({ entryPin: PIN });
  seat.state.manifest = { snapshotHash: 'sha256:CORRUPT' };
  const opts = { sabotage: null };
  const t1 = route(seat, { fn: () => 42 }, opts).ticket;
  const t2 = route(seat, { fn: () => 43 }, opts).ticket;
  const r1 = awaitReply(seat, t1);
  check('PC-load-failed-shape', () => {
    assert.equal(r1.reply.error.class, LOAD_FAILED);
    assert.match(r1.reply.error.message, /manifest mismatch/);
  });
  check('PC-all-queued-synthesised', () => {
    assert.equal(seat.replies.get(t2).error.class, LOAD_FAILED);
  });
  check('PC-state-failed-error-retained', () => {
    assert.equal(seat.state.status, ':failed');
    assert.equal(seat.state.error.class, LOAD_FAILED);
    assert.equal(seat.instance, null);
    assert.equal(seat.servedCount, 0);              // nothing served
  });
  // repair the manifest; the NEXT routed request retries, and the
  // failed attempt's requests are not replayed
  seat.state.manifest = { snapshotHash: 'sha256:good' };
  const t3 = route(seat, { fn: () => 46 }, opts).ticket;
  const r3 = awaitReply(seat, t3);
  check('PC-retry-succeeds', () => {
    assert.equal(r3.reply.value, 46);
    assert.equal(seat.state.status, ':resident');
    assert.equal(seat.state.attempt, 2);
    assert.equal(seat.servedCount, 1);              // only the new call
  });
}

// ---------- P-C2: killed load (instantiate trap) ----------
{
  const seat = makeSeat({ entryPin: PIN });
  seat.state.manifest = { snapshotHash: 'sha256:good' };
  const t1 = route(seat, { fn: () => 1 }, { sabotage: 'instantiate' }).ticket;
  const r1 = awaitReply(seat, t1);
  check('PC2-trap-load-failed', () => {
    assert.equal(r1.reply.error.class, LOAD_FAILED);
    assert.match(r1.reply.error.message, /instantiate trap/);
    assert.equal(seat.state.status, ':failed');
  });
}

console.log('MINI-LAZY DONE fails=' + fails);
process.exit(fails ? 1 : 0);
