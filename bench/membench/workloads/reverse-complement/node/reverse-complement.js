// reverse-complement — Benchmarks Game task, from the published
// spec. Lane C Track 1 port. Variant: rules-faithful. Must match
// the C reference (../c/reverse-complement.c) byte for byte on the
// same input.

import fs from "fs";

const COMP = new Map();
for (const [from, to] of Object.entries({
  A: "T", B: "V", C: "G", D: "H", H: "D", K: "M", M: "K", N: "N",
  R: "Y", S: "S", T: "A", U: "A", V: "B", W: "W", Y: "R",
})) {
  COMP.set(from, to);
  COMP.set(from.toLowerCase(), to);
}

function main() {
  const input = fs.readFileSync(0, "utf8");
  const out = [];
  let header = null;
  let seq = "";

  function flush() {
    if (header === null) return;
    out.push(header + "\n");
    let i = seq.length;
    while (i > 0) {
      const take = Math.min(i, 60);
      let line = "";
      for (let j = 0; j < take; j++) {
        const ch = seq[i - 1 - j];
        line += COMP.has(ch) ? COMP.get(ch) : ch;
      }
      out.push(line + "\n");
      i -= take;
    }
  }

  for (const line of input.split("\n")) {
    if (line.startsWith(">")) {
      flush();
      header = line;
      seq = "";
    } else {
      seq += line;
    }
  }
  flush();
  process.stdout.write(out.join(""));
}

main();
