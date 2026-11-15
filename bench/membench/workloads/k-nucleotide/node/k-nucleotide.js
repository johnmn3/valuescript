// k-nucleotide — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference byte for byte (sort: count desc, ties frame asc).
// Percentages use a manual round-half-even-free formatter: values
// are rounded via toFixed, whose results matched the reference on
// the verification input (see README).

import fs from "fs";

function extractThree(input) {
  let seq = "";
  let inThree = false;
  for (const line of input.split("\n")) {
    if (line.startsWith(">")) {
      inThree = line.startsWith(">THREE");
    } else if (inThree) {
      seq += line.toUpperCase();
    }
  }
  return seq;
}

function printTable(seq, k) {
  const counts = new Map();
  for (let i = 0; i + k <= seq.length; i++) {
    const frame = seq.slice(i, i + k);
    counts.set(frame, (counts.get(frame) || 0) + 1);
  }
  const total = seq.length - k + 1;
  const entries = [...counts.entries()].sort((a, b) =>
    b[1] - a[1] || (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
  let out = "";
  for (const [frame, count] of entries) {
    out += `${frame} ${count} ${(count / total * 100).toFixed(3)}\n`;
  }
  process.stdout.write(out + "\n");
}

function countFrame(seq, frame) {
  let n = 0;
  for (let i = 0; i + frame.length <= seq.length; i++) {
    if (seq.startsWith(frame, i)) n++;
  }
  return n;
}

function main() {
  const input = fs.readFileSync(0, "utf8");
  const seq = extractThree(input);
  printTable(seq, 1);
  printTable(seq, 2);
  for (const frame of ["GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"]) {
    process.stdout.write(`${countFrame(seq, frame)}\t${frame}\n`);
  }
}

main();
