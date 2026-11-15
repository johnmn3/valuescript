// kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
// Variant: rules-faithful — this IS the original's algorithm
// (flat Float64Array, B transposed, k ascending); the TCP timing
// harness is stripped and the output carries the row's checksum
// lines (center + full sum at 10 decimals).

function matGen(n, seed) {
  const m = new Float64Array(n * n);
  const tmp = seed / n / n;
  for (let i = 0; i < n; i++) {
    for (let j = 0; j < n; j++) {
      m[i * n + j] = tmp * (i - j) * (i + j);
    }
  }
  return m;
}

function matMul(a, b, n) {
  const c = new Float64Array(n * n);
  const bt = new Float64Array(n * n);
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
  let sum = 0;
  for (let i = 0; i < n * n; i++) sum += c[i];
  return [c[(n / 2) * n + (n / 2)], sum];
}

function main() {
  const n = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 1500;
  const [center, sum] = calc(n);
  process.stdout.write(`center ${center.toFixed(10)}\nsum ${sum.toFixed(10)}\n`);
}

main();
