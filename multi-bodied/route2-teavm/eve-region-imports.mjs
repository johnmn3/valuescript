// Satisfies the eve.region import group over one Route 2 buffer.
// The name bytes are this instance's request scratch: name_reset
// overwrites them before name_byte fills the next name. They are not
// published into the shared buffer.
import fs from 'node:fs';
import path from 'node:path';
import { createCommon, table } from './region-table.mjs';

export function bindRegion(sab, snapDir, wasmMemory, bodyText) {
  const tbl = table(sab, bodyText !== undefined ? { reserveFor: () => 0 } : {});
  const name = new Uint8Array(64);
  let nameLen = 0;
  let lastBase = 0n;
  let lastLen = 0n;
  const dir = snapDir || '';
  return {
    tbl,
    install(importObj) {
      importObj['eve.region'] = {
        name_reset: () => { name.fill(0); nameLen = 0; },
        name_byte: (b) => { if (nameLen < 63) name[nameLen++] = b & 0xff; },
        open: (reserve) => {
          const nm = Buffer.from(name.subarray(0, nameLen)).toString('utf8');
          try {
            const w = tbl.open(nm, Number(reserve));
            lastBase = BigInt(w.base);
            lastLen = BigInt(w.length);
            return lastBase;
          } catch (e) {
            console.error('[eve.region] open refused:', e.message);
            lastBase = -1n;
            lastLen = 0n;
            return -1n;
          }
        },
        open_length: () => lastLen,
        state: () => {
          const nm = Buffer.from(name.subarray(0, nameLen)).toString('utf8');
          return tbl.stateOf(nm);
        },
        force: () => {
          try { return BigInt(tbl.force(dir)); }
          catch (e) { console.error('[eve.region] force failed:', e.message); return -1n; }
        },
        i32_load: (off) => tbl.i32Load(off),
        i32_store: (off, v) => { tbl.i32Store(off, v); },
        i32_cas: (off, exp, repl) => tbl.i32Cas(off, exp, repl),
        i32_add: (off, v) => tbl.i32Add(off, v),
        i32_exchange: (off, v) => tbl.i32Exchange(off, v),
        i64_load: (off) => tbl.i64Load(off),
        i64_store: (off, v) => { tbl.i64Store(off, v); },
        i64_cas: (off, exp, repl) => tbl.i64Cas(off, exp, repl),
        i64_add: (off, v) => tbl.i64Add(off, v),
        i32_wait: (off, exp, timeoutMs) => tbl.i32Wait(off, exp, timeoutMs),
        i32_notify: (off, n) => tbl.i32Notify(off, n),
      };
      if (wasmMemory) importObj['eve.region'].memory = wasmMemory;
      const jname = [];
      const jfd = new Map();
      const jpath = new Map();
      const jlock = new Map();
      let jnext = 1;
      importObj['eve.journal'] = {
        name_reset: () => { jname.length = 0; },
        name_byte: (b) => { if (jname.length < 255) jname.push(b & 255); },
        open: () => {
          const p = Buffer.from(jname).toString('utf8');
          fs.mkdirSync(path.dirname(p), { recursive: true });
          // 'a+' is wrong: on Linux the kernel ignores write() positions in
          // O_APPEND, so write_at(pos) appends. JournalProbe then reports
          // SIZE=68 BAD=4 SUM=2016 instead of positional SIZE=64 BAD=0 SUM=2656.
          // O_RDWR|O_CREAT matches the C host (eve_region.c) and keeps pwrite
          // semantics. Do not go back to 'a+'.
          const fd = fs.openSync(p, fs.constants.O_RDWR | fs.constants.O_CREAT, 0o644);
          const id = jnext++;
          jfd.set(id, fd);
          jpath.set(id, p);
          return id;
        },
        lock: (id) => {
          const p = jpath.get(id) + '.lock';
          for (;;) {
            try {
              jlock.set(id, fs.openSync(p, 'wx'));
              return;
            } catch (e) {
              Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 2);
            }
          }
        },
        unlock: (id) => {
          const lfd = jlock.get(id);
          if (lfd !== undefined) {
            fs.closeSync(lfd);
            jlock.delete(id);
            try { fs.unlinkSync(jpath.get(id) + '.lock'); } catch (e) { /* the other side took it */ }
          }
        },
        size: (id) => BigInt(fs.fstatSync(jfd.get(id)).size),
        read_at: (id, pos) => {
          const b = Buffer.alloc(1);
          const n = fs.readSync(jfd.get(id), b, 0, 1, Number(pos));
          return n === 1 ? b[0] : -1;
        },
        write_at: (id, pos, v) => {
          fs.writeSync(jfd.get(id), Buffer.from([v & 255]), 0, 1, Number(pos));
        },
        truncate: (id) => { fs.ftruncateSync(jfd.get(id), 0); },
        force: (id) => { fs.fsyncSync(jfd.get(id)); },
        close: (id) => { fs.closeSync(jfd.get(id)); jfd.delete(id); },
      };
      const body = Buffer.from(bodyText || '', 'utf8');
      importObj['eve.body'] = {
        len: () => body.length,
        byte_at: (i) => body[i] || 0,
      };
    },
  };
}

export function freshRegion(snapDir, totalBytes) {
  const sab = createCommon({ totalBytes });
  return bindRegion(sab, snapDir);
}
