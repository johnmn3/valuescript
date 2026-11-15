// fasta — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference (../c/fasta.c) byte for byte at the same n: LCG draws
// are IEEE doubles (exact here — the LCG state stays under 2^31 and
// the division is one IEEE op), cumulative tables built by
// successive addition in table order.

const ALU =
  "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG" +
  "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA" +
  "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT" +
  "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA" +
  "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG" +
  "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC" +
  "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

let last = 42;
function genRandom() {
  last = (last * 3877 + 29573) % 139968;
  return last / 139968.0;
}

function cumulative(t) {
  let sum = 0.0;
  for (const e of t) {
    sum += e[1];
    e[1] = sum;
  }
}

function pick(t, r) {
  for (const e of t) if (r < e[1]) return e[0];
  return t[t.length - 1][0];
}

function main() {
  const n = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 1000;
  const iub = [
    ["a", 0.27], ["c", 0.12], ["g", 0.12], ["t", 0.27],
    ["B", 0.02], ["D", 0.02], ["H", 0.02], ["K", 0.02],
    ["M", 0.02], ["N", 0.02], ["R", 0.02], ["S", 0.02],
    ["V", 0.02], ["W", 0.02], ["Y", 0.02],
  ];
  const homo = [
    ["a", 0.3029549426680], ["c", 0.1979883004921],
    ["g", 0.1975473066391], ["t", 0.3015094502008],
  ];
  cumulative(iub);
  cumulative(homo);

  const out = [];
  out.push(">ONE Homo sapiens alu\n");
  {
    let count = 2 * n;
    let pos = 0;
    while (count > 0) {
      const take = Math.min(count, 60);
      let line = "";
      for (let i = 0; i < take; i++) {
        line += ALU[pos];
        pos = (pos + 1) % ALU.length;
      }
      out.push(line + "\n");
      count -= take;
    }
  }
  out.push(">TWO IUB ambiguity codes\n");
  writeRandom(out, iub, 3 * n);
  out.push(">THREE Homo sapiens frequency\n");
  writeRandom(out, homo, 5 * n);
  process.stdout.write(out.join(""));
}

function writeRandom(out, t, count) {
  while (count > 0) {
    const take = Math.min(count, 60);
    let line = "";
    for (let i = 0; i < take; i++) line += pick(t, genRandom());
    out.push(line + "\n");
    count -= take;
  }
}

main();
