#!/usr/bin/env node
/**
 * kostya/benchmarks — Prime sieve + trie lookup (ValueScript entry).
 *
 * Finds all primes up to 5,000,000 using an Atkin sieve, builds a trie
 * of their decimal representations, and searches for all primes starting
 * with the prefix "32338".
 *
 * Two modes:
 *   "heap"  — plain JS objects for trie (stock Node.js approach). Default.
 *   "slab"  — Eve HAMT maps for trie nodes. Persistent immutable data
 *             structures — currently ~100x slower than heap due to
 *             per-node HAMT construction cost (350K inserts, each
 *             rebuilding the spine). Included as an optimization target.
 *
 * Run with mode argument:
 *   node bench/kostya/primes.js          # heap trie (default)
 *   node bench/kostya/primes.js slab     # slab trie (slow — optimization target)
 *
 * Protocol: TCP notify on port 9001 per kostya/benchmarks convention.
 */
import net from 'node:net';
import assert from 'node:assert';

// RESTORED 2026-11-20 (bench/language-suites-port) from atom.broker commit
// bb18e8e35088 (2026-09-11), blob c529b68ffc2f — the file was deleted there
// 2026-10-03 in ba91dce910ea ("retire the JS-host modules") and never
// reached valuescript. PORT: the slab substrate it imported
// (src/vs/core_surface_boot_artifact.mjs / core_host_boot_artifact.mjs)
// was retired with the JS-host layer and does not exist in present-day
// VS, so the slab bindings now load lazily, only in slab mode, and slab
// mode fails with that measured blocker instead of breaking heap mode
// at import time. Everything else is the spring file, byte for byte.
let slab = null;
async function loadSlab() {
  try {
    const surface = await import('../../src/vs/core_surface_boot_artifact.mjs');
    const host = await import('../../src/vs/core_host_boot_artifact.mjs');
    slab = { ...surface, ...host };
  } catch (e) {
    console.error('slab mode unavailable: src/vs/core_surface_boot_artifact.mjs / ' +
      'core_host_boot_artifact.mjs were retired with the JS-host layer ' +
      '(atom.broker ba91dce910ea, 2026-10-03) and are absent from present-day VS.');
    process.exit(1);
  }
}

const UPPER_BOUND = 5000000;
const PREFIX = 32338;

// ---------------------------------------------------------------------------
// TCP notify
// ---------------------------------------------------------------------------
function notify(msg) {
  return new Promise(resolve => {
    const client = net.connect(9001, 'localhost', () => {
      client.end(msg, 'utf8', () => {
        client.destroy();
        resolve();
      });
    }).on('error', resolve);
  });
}

// ---------------------------------------------------------------------------
// Atkin sieve (shared between heap and slab modes)
// ---------------------------------------------------------------------------
class Sieve {
  constructor(limit) {
    this.limit = limit;
    this.prime = new Int8Array(limit + 1);
  }

  toList() {
    const result = [2, 3];
    for (let p = 5; p <= this.limit; ++p) {
      if (this.prime[p]) result.push(p);
    }
    return result;
  }

  omitSquares() {
    for (let r = 5; r * r < this.limit; ++r) {
      if (this.prime[r]) {
        for (let i = r * r; i < this.limit; i += r * r) {
          this.prime[i] = 0;
        }
      }
    }
    return this;
  }

  step1(x, y) {
    const n = (4 * x * x) + (y * y);
    if (n <= this.limit && (n % 12 === 1 || n % 12 === 5)) {
      this.prime[n] = !this.prime[n];
    }
  }

  step2(x, y) {
    const n = (3 * x * x) + (y * y);
    if (n <= this.limit && n % 12 === 7) {
      this.prime[n] = !this.prime[n];
    }
  }

  step3(x, y) {
    const n = (3 * x * x) - (y * y);
    if (x > y && n <= this.limit && n % 12 === 11) {
      this.prime[n] = !this.prime[n];
    }
  }

  calc() {
    for (let x = 1; x * x < this.limit; ++x) {
      for (let y = 1; y * y < this.limit; ++y) {
        this.step1(x, y);
        this.step2(x, y);
        this.step3(x, y);
      }
    }
    return this.omitSquares();
  }
}

// ---------------------------------------------------------------------------
// Heap path — plain JS objects for trie (matches stock Node.js entry)
// ---------------------------------------------------------------------------
function generateTrieHeap(primes) {
  const root = { children: Object.create(null), terminal: false };
  for (const p of primes) {
    let head = root;
    for (const ch of p.toString()) {
      if (!head.children[ch]) {
        head.children[ch] = { children: Object.create(null), terminal: false };
      }
      head = head.children[ch];
    }
    head.terminal = true;
  }
  return root;
}

function findHeap(upperBound, prefix) {
  const primes = new Sieve(upperBound).calc();
  const strPrefix = prefix.toString();
  let head = generateTrieHeap(primes.toList());

  for (const ch of strPrefix) {
    head = head.children[ch];
    if (!head) return null;
  }

  const queue = [[head, strPrefix]];
  const result = [];
  while (queue.length > 0) {
    const [top, pfx] = queue.pop();
    if (top.terminal) result.push(pfx >>> 0);
    for (const ch of Object.keys(top.children)) {
      queue.splice(0, 0, [top.children[ch], pfx + ch]);
    }
  }
  result.sort((a, b) => a - b);
  return result;
}

// ---------------------------------------------------------------------------
// Slab path — Eve hash maps for trie nodes
//
// Each trie node is a slab hash map:
//   { ":terminal" true/false, ":0" <child>, ":1" <child>, ... ":9" <child> }
// ---------------------------------------------------------------------------
function generateTrieSlab(primes) {
  const { hashMap, assoc, get } = slab;
  let root = hashMap(':terminal', false);
  for (const p of primes) {
    const digits = p.toString();
    // Walk/build the path, collecting the spine for bottom-up update
    const spine = [root];
    const chars = [];
    let head = root;
    for (const ch of digits) {
      const key = ':' + ch;
      chars.push(key);
      let child = get(head, key);
      if (child == null) {
        child = hashMap(':terminal', false);
      }
      spine.push(child);
      head = child;
    }
    // Mark leaf as terminal
    spine[spine.length - 1] = assoc(spine[spine.length - 1], ':terminal', true);
    // Walk back up the spine, assoc-ing children into parents
    for (let i = spine.length - 2; i >= 0; i--) {
      spine[i] = assoc(spine[i], chars[i], spine[i + 1]);
    }
    root = spine[0];
  }
  return root;
}

function findSlab(upperBound, prefix) {
  const { get } = slab;
  const primes = new Sieve(upperBound).calc();
  const strPrefix = prefix.toString();
  let head = generateTrieSlab(primes.toList());

  for (const ch of strPrefix) {
    head = get(head, ':' + ch);
    if (head == null) return null;
  }

  const queue = [[head, strPrefix]];
  const result = [];
  while (queue.length > 0) {
    const [top, pfx] = queue.pop();
    if (get(top, ':terminal')) result.push(pfx >>> 0);
    // Iterate digit children
    for (let d = 0; d <= 9; d++) {
      const child = get(top, ':' + d);
      if (child != null) {
        queue.splice(0, 0, [child, pfx + d]);
      }
    }
  }
  result.sort((a, b) => a - b);
  return result;
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
(async function () {
  const mode = process.argv[2] || 'heap';
  const label = mode === 'heap' ? 'ValueScript/Node.js (heap)' : 'ValueScript (slab)';
  const find = mode === 'heap' ? findHeap : findSlab;

  if (mode !== 'heap') {
    await loadSlab();
    await slab.init();
  }

  // Verify
  const expected = [2, 23, 29];
  const actual = find(100, 2);
  assert.deepStrictEqual(actual.toString(), expected.toString());

  await notify(`${label}\t${process.pid}`);
  const results = find(UPPER_BOUND, PREFIX);
  await notify('stop');

  console.log(results);
})().catch(err => { console.error(err); process.exit(1); });
