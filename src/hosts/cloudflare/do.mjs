// do.mjs — the Cloudflare Durable Object host of the vs.host bridge (L18 C9). One `ProgramDO` instance per object holds
// ONE live program: its atoms are the object's in-memory state, suspended between requests by JSPI rather than blocked
// (wasi.mjs). A request is delivered into the program's loop as an `http` event; its `respond` op is the Response; a
// program that traps is replaced on the next request (wasi.mjs `Live`). `sql` ops are served by ctx.storage.sql
// (synchronous in a SQLite-backed object), `kv` by ctx.storage.kv, `timer` by setTimeout within the request and by
// ctx.storage.setAlarm for waits past it. The program's own alarm (`timer alarm ms`, vs.cf.worker/set-alarm!) is a due
// time kept in the object's storage; when it is due, alarm() delivers POST ALARM_PATH to the program as a request,
// answered like any other. Nothing is decided here; which object serves a request is the entry Worker program's
// (`host/do-fetch`), and what the alarm means is the program's, not this file's.
import program from './program.wasm';
import { Program, Live, bindOps, bindingOps, commonOps, envOf } from './wasi.mjs';

const ALARM_AFTER_MS = 30000;               // a wait longer than this is the object's alarm, not a timer held in the request
const ALARM_PATH = '/__vs/alarm';           // vs.cf.worker/ALARM-PATH
const PROGRAM_ALARM = 'vs\u0000alarm';      // the object's storage.kv key: the time (ms) the program's own alarm is due
// An object's program is never left suspended (wasi.mjs A PROGRAM IS NEVER LEFT SUSPENDED): an object idle IDLE_MS ends its
// program before the platform can evict it (MEASURED in local workerd: evicted and constructed afresh after 75 s idle), and
// an object constructed again in an isolate that still holds its predecessor ends the predecessor's program before its own
// starts. LIVES: this isolate's live object instances, by object id.
const IDLE_MS = 30000;
const LIVES = new Map();

export class ProgramDO {
  constructor(ctx, env) {
    this.ctx = ctx; this.env = env; this.timers = new Map();        // timers: rid -> the time (ms) its alarm answers
    const key = ctx.id ? String(ctx.id) : '', prev = LIVES.get(key);
    this.live = new Live((e, own) => {
      const me = this, timers = new Map(); this.timers = timers;       // a fresh program has no timers of the one that died
      const p = new Program(program, { env: envOf(e, { VS_HOST: 'cloudflare-do', VS_HOST_OPS: 'http,fetch,timer,kv,sql,do,binding,analytics,idb' }) });
      p.ops = bindOps(p, {
        ...own,
        fetch: commonOps.fetch,
        timer: { wait(rid, ms) {
          if (ms <= ALARM_AFTER_MS) { setTimeout(() => { this.timerWaits = (this.timerWaits || 0) + 1; this.answer(rid, true); }, ms); return; }
          timers.set(rid, Date.now() + ms); me.arm();
        }, count(rid) { this.answer(rid, this.timerWaits || 0); },
        async alarm(rid, ms) {
          if (!ctx.storage.kv) { this.fail(rid, 'timer alarm: the object has no storage.kv (not SQLite-backed)'); return; }
          ctx.storage.kv.put(PROGRAM_ALARM, Date.now() + ms); await me.arm(); this.answer(rid, true);
        } },
        ...bindingOps(e, ctx.storage),
      });
      return p;
    }, { idleMs: IDLE_MS });
    if (prev) this.live.after = prev.close('the object was constructed again');
    LIVES.set(key, this.live);
  }
  arm() {
    const due = [...this.timers.values()], at = this.ctx.storage.kv?.get(PROGRAM_ALARM);
    if (at != null) due.push(at);
    return due.length ? this.ctx.storage.setAlarm(Math.min(...due)) : undefined;
  }
  async alarm() {
    const p = this.live.program, now = Date.now(), kv = this.ctx.storage.kv;
    for (const [rid, at] of [...this.timers]) if (at <= now) { this.timers.delete(rid); if (p) p.answer(rid, true); }
    const at = kv?.get(PROGRAM_ALARM);
    if (at != null && at <= now) {
      kv.delete(PROGRAM_ALARM);
      await this.live.fetch(new Request('https://do' + ALARM_PATH, { method: 'POST' }), this.env);   // its platform calls run in this alarm's turn
    }
    await this.arm();
  }
  fetch(request) { return this.live.fetch(request, this.env, this.ctx); }   // the object's state: the turn's waitUntil
}
