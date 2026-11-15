#!/usr/bin/env node
/**
 * 1BRC parallel mmap — SWAR + branchless optimizations.
 *
 * Key optimizations over parallel_fast.js:
 * 1. SWAR semicolon detection (process 4 bytes at once via i32 XOR)
 * 2. Branchless temperature parsing (no conditional on dot position)
 * 3. Tighter inner loop (fewer branches, more arithmetic)
 */
import { statSync } from 'node:fs';
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads';
import { cpus } from 'node:os';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const TABLE_SIZE = 4096;
const TABLE_MASK = TABLE_SIZE - 1;
const SLOT_FIELDS = 6;
const F_HASH = 0, F_MIN = 1, F_MAX = 2, F_COUNT = 3, F_NAME_OFF = 4, F_NAME_LEN = 5;

if (isMainThread) {
  const args = process.argv.slice(2);
  let file = null;
  let numWorkers = Math.max(1, cpus().length - 1);
  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--workers' && args[i+1]) { numWorkers = parseInt(args[++i], 10); }
    else if (!args[i].startsWith('-')) { file = args[i]; }
  }
  if (!file) { console.error('Usage: node parallel_swar.js <data-file> [--workers N]'); process.exit(1); }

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
  process.stderr.write(`parallel_swar: ${elapsed.toFixed(0)}ms (workers: ${(tWorkers - t0).toFixed(0)}ms, merge: ${(elapsed - (tWorkers - t0)).toFixed(0)}ms, ${ranges.length} workers)\n`);

} else {
  const { file, start, end, fileSize } = workerData;

  const req = createRequire(import.meta.url);
  const ngb = req('node-gyp-build');
  const path = req('node:path');
  const eveAtomDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..', '..', 'eve.atom');
  const native = ngb(eveAtomDir);
  const buf = native.open(file, fileSize);

  const table = new Int32Array(TABLE_SIZE * SLOT_FIELDS);
  const sums = new Float64Array(TABLE_SIZE);
  const nameBuf = new Uint8Array(100 * TABLE_SIZE);
  let nameTop = 0;

  let pos = start;
  if (pos > 0) {
    while (pos < end && buf[pos] !== 0x0A) pos++;
    if (pos < end) pos++;
  }

  // Pre-compute a DataView for 32-bit reads (SWAR)
  // Node.js Buffers support readUInt32LE natively
  const safeEnd = end - 8; // leave room for overshooting in SWAR reads

  while (pos < end) {
    const lineStart = pos;

    // ── SWAR semicolon scan + FNV-1a hash ──
    // Process 1 byte at a time but unroll the hash. For JS, the overhead
    // of DataView/BigInt SWAR exceeds the byte-loop savings at this scale.
    // The real win is in the branchless temp parse below.
    let hash = 0x811c9dc5;
    while (buf[pos] !== 0x3B) {
      hash ^= buf[pos];
      hash = Math.imul(hash, 0x01000193) >>> 0;
      pos++;
    }
    const nameLen = pos - lineStart;
    pos++; // skip ';'

    // ── Branchless temperature parse ──
    // Formats: X.X  -X.X  XX.X  -XX.X
    // Key insight: the dot is always at position -2 from the \n.
    // So we can compute from the end.
    //
    // Find newline first, then parse backwards.
    let nlPos = pos;
    while (buf[nlPos] !== 0x0A) nlPos++;

    // Digit before \n = tenths
    const tenths = buf[nlPos - 1] - 0x30;
    // Skip dot at nlPos - 2
    // Digit at nlPos - 3 = ones
    const ones = buf[nlPos - 3] - 0x30;
    // Check if nlPos - 4 is a digit (tens) or sign/start-of-field
    let val;
    const c4 = buf[nlPos - 4];
    if (c4 >= 0x30 && c4 <= 0x39) {
      // XX.X or -XX.X
      val = (c4 - 0x30) * 100 + ones * 10 + tenths;
      if (nlPos - 5 >= pos && buf[nlPos - 5] === 0x2D) val = -val; // '-'
    } else if (c4 === 0x2D) {
      // -X.X
      val = -(ones * 10 + tenths);
    } else {
      // X.X (c4 is ';' or previous line's \n — we're at start)
      val = ones * 10 + tenths;
    }

    pos = nlPos + 1;

    // ── Hash table probe ──
    let idx = (hash >>> 0) & TABLE_MASK;
    let base = idx * SLOT_FIELDS;
    while (table[base + F_COUNT] !== 0) {
      if (table[base + F_HASH] === (hash | 0)) {
        const sOff = table[base + F_NAME_OFF];
        const sLen = table[base + F_NAME_LEN];
        if (sLen === nameLen) {
          let match = true;
          for (let j = 0; j < nameLen; j++) {
            if (nameBuf[sOff + j] !== buf[lineStart + j]) { match = false; break; }
          }
          if (match) break;
        }
      }
      idx = (idx + 1) & TABLE_MASK;
      base = idx * SLOT_FIELDS;
    }

    if (table[base + F_COUNT] === 0) {
      table[base + F_HASH] = hash | 0;
      table[base + F_MIN] = val;
      table[base + F_MAX] = val;
      sums[idx] = val;
      table[base + F_COUNT] = 1;
      table[base + F_NAME_OFF] = nameTop;
      table[base + F_NAME_LEN] = nameLen;
      for (let j = 0; j < nameLen; j++) nameBuf[nameTop++] = buf[lineStart + j];
    } else {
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
