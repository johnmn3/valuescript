// Route 2 memory-1 layout (header, directory, slot table, data), the
// shared buffer behind the eve.region import group. This is the TeaVM
// replacement for the JavaBox character devices /dev/evemem and /dev/eve.
// There is no journal. The header words (directory lock, count, force
// lock, force generation, next slot) are the Route 2 directory itself,
// plan §10 "Eve region … Route 2 reserved windows grown in place".
//
// A window's base never moves. force writes new files and then renames
// manifest.json; that rename is the snapshot commit. EVJ1 is not this.
import fs from 'node:fs';
import path from 'node:path';

export const HEADER_BYTES = 4096;
export const ENTRY_BYTES = 128;
export const MAX_ENTRIES = 120;
export const SLOT_BYTES = 16 * 2 ** 20;
const SLOT_TABLE = HEADER_BYTES + MAX_ENTRIES * ENTRY_BYTES;
const MAGIC = 0x32564545;

const dataBase = (totalBytes) => {
  const slots = Math.floor(totalBytes / SLOT_BYTES);
  return Math.ceil((SLOT_TABLE + 4 * slots) / SLOT_BYTES) * SLOT_BYTES;
};

export function defaultReserveFor(name) {
  if (/\.slab6$/.test(name)) return 2 * 2 ** 30;
  if (/\.slab[0-5]$/.test(name)) return 256 * 2 ** 20;
  return SLOT_BYTES;
}

export function createCommon({ totalBytes = 64 * 2 ** 20 } = {}) {
  const common = new SharedArrayBuffer(totalBytes);
  new DataView(common).setInt32(0, MAGIC, true);
  return common;
}

export function table(common, { reserveFor = defaultReserveFor } = {}) {
  const i32 = new Int32Array(common);
  const i64 = new BigInt64Array(common);
  const dv = new DataView(common);
  const DATA_BASE = dataBase(common.byteLength);
  const TOTAL_SLOTS = Math.floor((common.byteLength - DATA_BASE) / SLOT_BYTES);
  const entryOff = (i) => HEADER_BYTES + i * ENTRY_BYTES;
  const windowBase = (i) => dv.getFloat64(entryOff(i) + 16, true);
  const windowCap = (i) => dv.getFloat64(entryOff(i) + 24, true);
  const count = () => Atomics.load(i32, 8 / 4);

  function lock(wordOff) {
    const ix = wordOff / 4;
    while (Atomics.compareExchange(i32, ix, 0, 1) !== 0) Atomics.wait(i32, ix, 1, 2);
  }
  function unlock(wordOff) {
    Atomics.store(i32, wordOff / 4, 0);
    Atomics.notify(i32, wordOff / 4);
  }
  function nameAt(i) {
    const e = entryOff(i);
    const u8 = new Uint8Array(common, e + 40, 64);
    let n = 0;
    while (n < 63 && u8[n] !== 0) n++;
    return Buffer.from(u8.slice(0, n)).toString('utf8');
  }
  function find(name) {
    const n = count();
    for (let i = 0; i < n; i++) if (nameAt(i) === name) return i;
    return -1;
  }
  const lengthOf = (i) => dv.getFloat64(entryOff(i) + 8, true);

  function open(name, size) {
    const nb = Buffer.from(name, 'utf8');
    if (nb.length > 63) throw new Error('region-table: name too long: ' + name);
    lock(4);
    try {
      let i = find(name);
      let created = false;
      if (i < 0) {
        i = count();
        if (i >= MAX_ENTRIES) throw new Error('region-table: directory full (' + MAX_ENTRIES + ')');
        const cap = Math.max(1, Math.ceil(Math.max(reserveFor(name), size) / SLOT_BYTES)) * SLOT_BYTES;
        const slot = Atomics.load(i32, 20 / 4);
        const nslots = cap / SLOT_BYTES;
        if (slot + nslots > TOTAL_SLOTS) {
          throw new Error('region-table: common memory exhausted: window ' + name + ' needs ' + nslots +
                          ' slots, ' + (TOTAL_SLOTS - slot) + ' left');
        }
        for (let k = 0; k < nslots; k++) i32[SLOT_TABLE / 4 + slot + k] = i + 1;
        Atomics.store(i32, 20 / 4, slot + nslots);
        const e = entryOff(i);
        new Uint8Array(common, e + 40, nb.length).set(nb);
        dv.setFloat64(e + 8, size, true);
        dv.setFloat64(e + 16, DATA_BASE + slot * SLOT_BYTES, true);
        dv.setFloat64(e + 24, cap, true);
        Atomics.store(i32, (e + 4) / 4, 1);
        Atomics.store(i32, e / 4, 2);
        Atomics.store(i32, 8 / 4, i + 1);
        created = true;
      } else if (size > lengthOf(i)) {
        if (size > windowCap(i)) {
          throw new Error('region-table: window ' + name + ' asked for ' + size +
                          ' bytes, past its reservation of ' + windowCap(i));
        }
        dv.setFloat64(entryOff(i) + 8, size, true);
        Atomics.store(i32, (entryOff(i) + 4) / 4, 1);
      }
      return { base: windowBase(i), length: lengthOf(i), created };
    } finally {
      unlock(4);
    }
  }

  function stateOf(name) {
    const i = find(name);
    return i < 0 ? -1 : Atomics.load(i32, entryOff(i) / 4);
  }

  function touch(pos) {
    if (pos < DATA_BASE) return;
    const owner = i32[SLOT_TABLE / 4 + Math.floor((pos - DATA_BASE) / SLOT_BYTES)];
    if (owner > 0) Atomics.store(i32, (entryOff(owner - 1) + 4) / 4, 1);
  }

  const readManifest = (snapDir) => {
    const mf = path.join(snapDir, 'manifest.json');
    return fs.existsSync(mf) ? JSON.parse(fs.readFileSync(mf, 'utf8')) : { windows: {} };
  };
  let seenManifest = { gen: -1, dir: null, windows: {} };

  function force(snapDir) {
    {
      const n0 = count();
      let any = false;
      for (let i = 0; i < n0 && !any; i++) any = Atomics.load(i32, (entryOff(i) + 4) / 4) === 1;
      if (!any) return 0;
    }
    lock(12);
    const cleared = [];
    const fresh = [];
    try {
      fs.mkdirSync(snapDir, { recursive: true });
      const cur = Atomics.load(i32, 16 / 4);
      if (seenManifest.gen !== cur || seenManifest.dir !== snapDir) {
        seenManifest = { gen: cur, dir: snapDir, windows: readManifest(snapDir).windows };
      }
      const prev = seenManifest.windows;
      const gen = cur + 1;
      const n = count();
      const windows = {};
      for (let i = 0; i < n; i++) {
        const name = nameAt(i);
        lock(4);
        let len, dirty;
        try {
          len = lengthOf(i);
          dirty = Atomics.exchange(i32, (entryOff(i) + 4) / 4, 0) === 1;
        } finally {
          unlock(4);
        }
        const had = prev[name];
        if (dirty || !had || had.len !== len) {
          cleared.push(i);
          const file = name.replaceAll('/', '__') + '.g' + gen;
          const fd = fs.openSync(path.join(snapDir, file), 'w');
          try {
            fs.writeSync(fd, new Uint8Array(common, windowBase(i), len));
            fs.fsyncSync(fd);
          } finally {
            fs.closeSync(fd);
          }
          fresh.push(file);
          windows[name] = { file, len };
        } else {
          windows[name] = had;
        }
      }
      if (fresh.length > 0) {
        const tmp = path.join(snapDir, 'manifest.json.tmp');
        const fd = fs.openSync(tmp, 'w');
        try { fs.writeSync(fd, JSON.stringify({ gen, windows })); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
        fs.renameSync(tmp, path.join(snapDir, 'manifest.json'));
        const dfd = fs.openSync(snapDir, 'r');
        try { fs.fsyncSync(dfd); } finally { fs.closeSync(dfd); }
        const live = new Set(Object.values(windows).map((w) => w.file));
        for (const w of Object.values(prev)) {
          if (!live.has(w.file)) { try { fs.unlinkSync(path.join(snapDir, w.file)); } catch (e) { /* already gone */ } }
        }
        Atomics.store(i32, 16 / 4, gen);
        seenManifest = { gen, dir: snapDir, windows };
      }
      return fresh.length;
    } catch (e) {
      for (const i of cleared) Atomics.store(i32, (entryOff(i) + 4) / 4, 1);
      for (const f of fresh) { try { fs.unlinkSync(path.join(snapDir, f)); } catch (e2) { /* never written */ } }
      throw e;
    } finally {
      unlock(12);
    }
  }

  function load(snapDir) {
    const { windows, gen } = readManifest(snapDir);
    let n = 0;
    for (const [name, { file, len }] of Object.entries(windows)) {
      const bytes = fs.readFileSync(path.join(snapDir, file));
      if (bytes.length !== len) throw new Error('region-table: snapshot corrupt: ' + name);
      const { base } = open(name, len);
      new Uint8Array(common, base, len).set(bytes);
      n++;
    }
    for (let i = 0; i < count(); i++) Atomics.store(i32, (entryOff(i) + 4) / 4, 0);
    if (gen) Atomics.store(i32, 16 / 4, gen);
    return n;
  }

  const i32at = (off) => Number(off) / 4;
  return {
    common, count, open, stateOf, force, load, nameAt, lengthOf,
    i32Load: (off) => Atomics.load(i32, i32at(off)),
    i32Store: (off, v) => { Atomics.store(i32, i32at(off), v | 0); touch(Number(off)); },
    i32Cas: (off, exp, repl) => { const r = Atomics.compareExchange(i32, i32at(off), exp | 0, repl | 0); touch(Number(off)); return r; },
    i32Add: (off, v) => { const r = Atomics.add(i32, i32at(off), v | 0); touch(Number(off)); return r; },
    i32Exchange: (off, v) => { const r = Atomics.exchange(i32, i32at(off), v | 0); touch(Number(off)); return r; },
    i64Load: (off) => Atomics.load(i64, Number(off) / 8),
    i64Store: (off, v) => { Atomics.store(i64, Number(off) / 8, v); touch(Number(off)); },
    i64Cas: (off, exp, repl) => { const r = Atomics.compareExchange(i64, Number(off) / 8, exp, repl); touch(Number(off)); return r; },
    i64Add: (off, v) => { const r = Atomics.add(i64, Number(off) / 8, v); touch(Number(off)); return r; },
    i32Wait: (off, exp, timeoutMs) => {
      const w = Atomics.wait(i32, i32at(off), exp | 0, timeoutMs >>> 0);
      return w === 'ok' ? 0 : w === 'not-equal' ? 1 : 2;
    },
    i32Notify: (off, n) => Atomics.notify(i32, i32at(off), n | 0),
  };
}
