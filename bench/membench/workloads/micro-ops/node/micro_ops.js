// VS micro-op suite — Node anchor (Track 3). Variant:
// rules-faithful. The cross-language anchor subset of
// ../PREDICTIONS.md: the same op loops, printing a result
// checksum so the work cannot be optimized away. Bytes/op
// measurement is the pilot's job via the Lane B adapters; this
// program is the portable anchor source.

const reps = process.argv[2] ? parseInt(process.argv[2], 10) : 200000;
let acc = 0;

// integer add, SMI range
for (let i = 0; i < reps; i++) acc += (i % 100) + 1;
// integer add, large results
for (let i = 0; i < reps; i++) acc += i + 100000;
// double add
for (let i = 0; i < reps; i++) acc += Math.trunc((i + 1.5) * 2);
// short string concat
for (let i = 0; i < reps; i++) acc += ("a" + i).length;
// small map assoc (fresh Map per op, mirroring persistent assoc)
const base = new Map([["id", 1], ["kind", 2], ["tag", 3], ["parent", 6]]);
for (let i = 0; i < reps; i++) {
  const m2 = new Map(base);
  m2.set("parent", i);
  acc += m2.size;
}

console.log(`checksum ${acc}`);
