// fannkuch-redux — Track 1 (optional row). Variant:
// rules-faithful. The Benchmarks Game task per the C
// reference's spec: rotation-counter permutation order,
// prefix flips until the first element is 1, alternating
// checksum, maximum flips.

const n = process.argv[2] ? parseInt(process.argv[2], 10) : 7;
const perm = Array.from({ length: n }, (_, i) => i);
const work = new Array(n).fill(0);
const count = new Array(n).fill(0);

let checksum = 0;
let maxflips = 0;
let sign = 1;
for (;;) {
  const first = perm[0];
  if (first !== 0) {
    for (let i = 0; i < n; i++) work[i] = perm[i];
    let flips = 0;
    let f = first;
    while (f !== 0) {
      for (let lo = 0, hi = f; lo < hi; lo++, hi--) {
        const t = work[lo]; work[lo] = work[hi]; work[hi] = t;
      }
      flips++;
      f = work[0];
    }
    checksum += sign * flips;
    if (flips > maxflips) maxflips = flips;
  }
  sign = -sign;
  let i = 1;
  for (;;) {
    const head = perm[0];
    for (let k = 0; k < i; k++) perm[k] = perm[k + 1];
    perm[i] = head;
    count[i]++;
    if (count[i] <= i) break;
    count[i] = 0;
    i++;
    if (i >= n) {
      console.log(`checksum = ${checksum}`);
      console.log(`Pfannkuchen(${n}) = ${maxflips}`);
      process.exit(0);
    }
  }
}
