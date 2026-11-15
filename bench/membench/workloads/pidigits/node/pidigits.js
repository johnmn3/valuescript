// pidigits — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Exact digits.
// Row algorithm: Machin in scaled BigInt arithmetic (see
// ../c/pidigits.c).

function arctanInv(scale, x) {
  let term = scale / BigInt(x);
  let sum = 0n;
  const x2 = BigInt(x * x);
  let negate = false;
  for (let k = 1n; term !== 0n; k += 2n) {
    const add = term / k;
    sum = negate ? sum - add : sum + add;
    term = term / x2;
    negate = !negate;
  }
  return sum;
}

function main() {
  const digits = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 1000;
  const guard = 15;
  const scale = 10n ** BigInt(digits + guard - 1);
  let pi = arctanInv(scale, 5) * 16n - arctanInv(scale, 239) * 4n;
  pi = pi / 10n ** BigInt(guard);
  const s = pi.toString();
  let out = "";
  for (let i = 0; i < digits; i += 10) {
    const take = Math.min(10, digits - i);
    out += s.slice(i, i + take).padEnd(10, " ") + "\t:" + (i + take) + "\n";
  }
  process.stdout.write(out);
}

main();
