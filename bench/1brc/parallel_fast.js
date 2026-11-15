#!/usr/bin/env node
/**
 * 1BRC parallel mmap — optimized hot loop.
 *
 * Key optimizations over parallel.js:
 * 1. No string allocation in hot loop — station name hashed as bytes
 * 2. Integer arithmetic throughout (temp × 10)
 * 3. Custom open-addressing hash table (not JS Map/Object)
 * 4. Station names decoded to strings only during merge
 */
import { statSync } from 'node:fs';
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads';
import { cpus } from 'node:os';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const TABLE_SIZE = 4096; // power of 2, >10× the ~400 unique stations
const TABLE_MASK = TABLE_SIZE - 1;

// Per-slot layout in a flat Int32Array:
//   [hash, min, max, count, nameOff, nameLen]
// Sum stored separately in Float64Array (avoids 64-bit int headaches)
const SLOT_FIELDS = 6;
const F_HASH = 0, F_MIN = 1, F_MAX = 2;
const F_COUNT = 3, F_NAME_OFF = 4, F_NAME_LEN = 5;

if (isMainThread) {
  const args = process.argv.slice(2);
  let file = null;
  let numWorkers = Math.max(1, cpus().length - 1);
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--workers' && args[i+1]) { numWorkers = parseInt(args[++i], 10); }
    else if (!args[i].startsWith('-')) { file = args[i]; }
  }
  if (!file) { console.error('Usage: node parallel_fast.js <data-file> [--workers N]'); process.exit(1); }

  const t0 = performance.now();
  const fileSize = statSync(file).size;
  const chunkSize = Math.ceil(fileSize / numWorkers);
  const ranges = [];
  for (let i = 0; i < numWorkers; i++) {
    const start = i * chunkSize;
    const end = Math.min((i + 1) * chunkSize, fileSize);
    if (start < fileSize) ranges.push({ start, end });
  }

  const thisFile = fileURLToPath(import.meta.url);
  const workerPromises = ranges.map(range =>
    new Promise((resolve, reject) => {
      const w = new Worker(thisFile, { workerData: { file, ...range, fileSize } });
      w.on('message', resolve);
      w.on('error', reject);
    })
  );

  const workerResults = await Promise.all(workerPromises);
  const tWorkers = performance.now();

  // Merge
  const merged = new Map();
  for (const { table, sums, nameBuf } of workerResults) {
    const names = Buffer.from(nameBuf);
    for (let i = 0; i < TABLE_SIZE; i++) {
      const base = i * SLOT_FIELDS;
      if (table[base + F_COUNT] === 0) continue;
      const nameOff = table[base + F_NAME_OFF];
      const nameLen = table[base + F_NAME_LEN];
      const name = names.toString('utf8', nameOff, nameOff + nameLen);
      const min = table[base + F_MIN];
      const max = table[base + F_MAX];
      const sum = sums[i];
      const count = table[base + F_COUNT];

      const s = merged.get(name);
      if (!s) {
        merged.set(name, { min, max, sum, count });
      } else {
        if (min < s.min) s.min = min;
        if (max > s.max) s.max = max;
        s.sum += sum;
        s.count += count;
      }
    }
  }

  const sorted = [...merged.entries()].sort((a, b) => a[0] < b[0] ? -1 : 1);
  const parts = sorted.map(([name, s]) => {
    const min = (s.min / 10).toFixed(1);
    const max = (s.max / 10).toFixed(1);
    const mean = (Math.round(s.sum * 10 / s.count) / 100).toFixed(1);
    return `${name}=${min}/${mean}/${max}`;
  });
  process.stdout.write('{' + parts.join(', ') + '}\n');

  const elapsed = performance.now() - t0;
  process.stderr.write(`parallel_fast: ${elapsed.toFixed(0)}ms (workers: ${(tWorkers - t0).toFixed(0)}ms, merge: ${(elapsed - (tWorkers - t0)).toFixed(0)}ms, ${ranges.length} workers)\n`);

} else {
  const { file, start, end, fileSize } = workerData;

  const req = createRequire(import.meta.url);
  const ngb = req('node-gyp-build');
  const path = req('node:path');
  const eveAtomDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..', 'eve.atom');
  const native = ngb(eveAtomDir);
  const buf = native.open(file, fileSize);

  // Hash table: flat Int32Array for fixed fields, Float64Array for sums
  const table = new Int32Array(TABLE_SIZE * SLOT_FIELDS);
  const sums = new Float64Array(TABLE_SIZE);
  // Name buffer: collect station name bytes (deduped by hash slot)
  const nameBuf = new Uint8Array(100 * TABLE_SIZE);
  let nameTop = 0;

  // Adjust start
  let pos = start;
  if (pos > 0) {
    while (pos < end && buf[pos] !== 0x0A) pos++;
    if (pos < end) pos++;
  }

  while (pos < end) {
    // ── Find semicolon + hash name ──
    const lineStart = pos;
    let hash = 0x811c9dc5; // FNV-1a offset basis
    while (buf[pos] !== 0x3B) { // ';'
      hash ^= buf[pos];
      hash = Math.imul(hash, 0x01000193) >>> 0;
      pos++;
    }
    const nameStart = lineStart;
    const nameLen = pos - lineStart;
    pos++; // skip ';'

    // ── Parse temperature as integer × 10 ──
    let neg = false;
    if (buf[pos] === 0x2D) { neg = true; pos++; }
    let val = buf[pos] - 0x30;
    pos++;
    if (buf[pos] !== 0x2E) {
      val = val * 10 + (buf[pos] - 0x30);
      pos++;
    }
    pos++; // skip '.'
    val = val * 10 + (buf[pos] - 0x30);
    if (neg) val = -val;
    pos++; // digit after dot
    if (buf[pos] === 0x0A) pos++; // skip \n

    // ── Hash table probe (open addressing, linear) ──
    let idx = (hash >>> 0) & TABLE_MASK;
    let base = idx * SLOT_FIELDS;
    while (table[base + F_COUNT] !== 0) {
      // Check if this slot has the same name
      if (table[base + F_HASH] === (hash | 0)) {
        const sNameOff = table[base + F_NAME_OFF];
        const sNameLen = table[base + F_NAME_LEN];
        if (sNameLen === nameLen) {
          let match = true;
          for (let j = 0; j < nameLen; j++) {
            if (nameBuf[sNameOff + j] !== buf[nameStart + j]) { match = false; break; }
          }
          if (match) break;
        }
      }
      idx = (idx + 1) & TABLE_MASK;
      base = idx * SLOT_FIELDS;
    }

    if (table[base + F_COUNT] === 0) {
      // New station — initialize slot
      table[base + F_HASH] = hash | 0;
      table[base + F_MIN] = val;
      table[base + F_MAX] = val;
      sums[idx] = val;
      table[base + F_COUNT] = 1;
      table[base + F_NAME_OFF] = nameTop;
      table[base + F_NAME_LEN] = nameLen;
      for (let j = 0; j < nameLen; j++) nameBuf[nameTop++] = buf[nameStart + j];
    } else {
      // Existing station — update
      if (val < table[base + F_MIN]) table[base + F_MIN] = val;
      if (val > table[base + F_MAX]) table[base + F_MAX] = val;
      sums[idx] += val;
      table[base + F_COUNT]++;
    }
  }

  parentPort.postMessage({
    table: Array.from(table),
    sums: Array.from(sums),
    nameBuf: Array.from(nameBuf.subarray(0, nameTop)),
  });
}
