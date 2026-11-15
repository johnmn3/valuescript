#!/usr/bin/env node
/**
 * kostya/benchmarks — Matrix multiplication (ValueScript entry).
 *
 * Multiplies two NxN matrices of Float64 values.
 * Uses Float64Array (typed arrays) — same data representation as
 * the stock Node.js entry but with flat row-major layout instead
 * of Array-of-Float64Array.
 *
 * Protocol: TCP notify on port 9001 per kostya/benchmarks convention.
 */
import net from 'node:net';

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
// Matrix ops — flat Float64Array, row-major
// ---------------------------------------------------------------------------
function matNew(n) {
  return new Float64Array(n * n);
}

function matGen(n, seed) {
  const m = matNew(n);
  const tmp = seed / n / n;
  for (let i = 0; i < n; i++) {
    for (let j = 0; j < n; j++) {
      m[i * n + j] = tmp * (i - j) * (i + j);
    }
  }
  return m;
}

function matMul(a, b, n) {
  const c = matNew(n);
  // Transpose b for cache-friendly access
  const bt = matNew(n);
  for (let i = 0; i < n; i++) {
    for (let j = 0; j < n; j++) {
      bt[i * n + j] = b[j * n + i];
    }
  }
  for (let i = 0; i < n; i++) {
    const rowA = i * n;
    for (let j = 0; j < n; j++) {
      const rowBt = j * n;
      let sum = 0;
      for (let k = 0; k < n; k++) {
        sum += a[rowA + k] * bt[rowBt + k];
      }
      c[rowA + j] = sum;
    }
  }
  return c;
}

function calc(n) {
  n = n >> 1 << 1;
  const a = matGen(n, 1.0);
  const b = matGen(n, 2.0);
  const c = matMul(a, b, n);
  return c[(n / 2) * n + (n / 2)];
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------
(async function () {
  const n = process.argv.length > 2 ? parseInt(process.argv[2]) : 100;

  // Verify
  const left = calc(101);
  const right = -18.67;
  if (Math.abs(left - right) > 0.1) {
    console.error(`${left} != ${right}`);
    process.exit(1);
  }

  await notify(`ValueScript (matmul)\t${process.pid}`);
  const result = calc(n);
  await notify('stop');

  console.log(result);
})().catch(err => { console.error(err); process.exit(1); });
