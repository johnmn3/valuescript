// regex-redux — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference byte for byte.

import fs from "fs";

const PATTERNS = [
  "agggtaaa|tttaccct",
  "[cgt]gggtaaa|tttaccc[acg]",
  "a[act]ggtaaa|tttacc[agt]t",
  "ag[act]gtaaa|tttac[agt]ct",
  "agg[act]taaa|ttta[agt]cct",
  "aggg[acg]aaa|ttt[cgt]ccct",
  "agggt[cgt]aa|tt[acg]accct",
  "agggta[cgt]a|t[acg]taccct",
  "agggtaa[cgt]|[acg]ttaccct",
];

const IUB = {
  B: "(C|G|T)", D: "(A|G|T)", H: "(A|C|T)", K: "(G|T)", M: "(A|C)",
  N: "(A|C|G|T)", R: "(A|G)", S: "(C|G)", U: "(T)", V: "(A|C|G)",
  W: "(A|T)", Y: "(C|T)",
};

function main() {
  const input = fs.readFileSync(0, "utf8");
  let seq = "";
  let inDesc = false;
  for (const c of input) {
    if (c === "\n") inDesc = false;
    else if (c === ">") inDesc = true;
    else if (!inDesc) seq += c;
  }

  let out = "";
  for (const pat of PATTERNS) {
    const matches = seq.match(new RegExp(pat, "g"));
    out += `${pat} ${matches ? matches.length : 0}\n`;
  }

  let replacedLen = 0;
  for (const c of seq) {
    const hit = IUB[c] || (c >= "a" && c <= "z" ? IUB[c.toUpperCase()] : undefined);
    replacedLen += hit ? hit.length : 1;
  }
  out += `\n${Buffer.byteLength(input)}\n${seq.length}\n${replacedLen}\n`;
  process.stdout.write(out);
}

main();
