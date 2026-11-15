// spectral-norm — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Float protocol:
// same operations, same order as the C reference.

function a(i, j) {
  const ij = i + j;
  return 1.0 / ((ij * (ij + 1)) / 2 + i + 1);
}

function multiplyAv(v, out) {
  const n = v.length;
  for (let i = 0; i < n; i++) {
    let sum = 0.0;
    for (let j = 0; j < n; j++) sum += a(i, j) * v[j];
    out[i] = sum;
  }
}

function multiplyAtv(v, out) {
  const n = v.length;
  for (let i = 0; i < n; i++) {
    let sum = 0.0;
    for (let j = 0; j < n; j++) sum += a(j, i) * v[j];
    out[i] = sum;
  }
}

function multiplyAtaV(v, out, tmp) {
  multiplyAv(v, tmp);
  multiplyAtv(tmp, out);
}

function main() {
  const n = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 5500;
  const u = new Float64Array(n).fill(1.0);
  const v = new Float64Array(n);
  const tmp = new Float64Array(n);
  for (let it = 0; it < 10; it++) {
    multiplyAtaV(u, v, tmp);
    multiplyAtaV(v, u, tmp);
  }
  let uv = 0.0, vv = 0.0;
  for (let i = 0; i < n; i++) {
    uv += u[i] * v[i];
    vv += v[i] * v[i];
  }
  process.stdout.write(Math.sqrt(uv / vv).toFixed(9) + "\n");
}

main();
