#!/usr/bin/env bash
# vs/test/alloc/run-benchmarks.sh — allocator perf benchmarks (ALLOC-P1..P8).
# Machine-noise rule (test plan F5): j.slaa.us is a shared 4-core box. Each
# benchmark runs 3x (each run itself the median of 3 internal reps); the median
# of each metric is reported with its min..max range, and RATIOS (not absolutes)
# are the result. Prints a summary table at the end.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
export PATH="/home/john/.local/bin:$PATH"
OUT="$(mktemp -d)"; trap 'rm -rf "$OUT"' EXIT
for b in p1 p2 p3 p4 p5 p6 p7 p8; do
  echo "== bench-$b (3 runs) ==" >&2
  for r in 1 2 3; do node "$HERE/bench-$b.mjs" >> "$OUT/$b.jsonl" 2> "$OUT/$b.err" \
    || { echo "bench-$b run $r FAILED:" >&2; cat "$OUT/$b.err" >&2; }; done
done
echo "load average during run: $(uptime | grep -o 'load average.*')" >&2
node -e '
const fs = require("fs");
const dir = process.argv[1];
const med = (a) => { const s = [...a].sort((x, y) => x - y); return s[Math.floor(s.length / 2)]; };
const nums = (ls, k) => ls.map((l) => l[k]).filter((v) => typeof v === "number");
const fmt = (a, d=2) => `${med(a).toFixed(d)} [${Math.min(...a).toFixed(d)}..${Math.max(...a).toFixed(d)}]`;
const rows = [];
for (const b of ["p1","p2","p3","p4","p5","p6","p7","p8"]) {
  const lines = fs.readFileSync(dir + "/" + b + ".jsonl", "utf8").trim().split("\n").filter(Boolean).map(JSON.parse);
  if (!lines.length) { rows.push([b, "NO DATA"]); continue; }
  const t = lines[0].test;
  let summary;
  if (b === "p1") summary = `4w/1w per-worker=${fmt(nums(lines,"ratio_4w_1w"))}x (w1 ${fmt(nums(lines,"w1_ns"),0)}ns, w4 ${fmt(nums(lines,"w4_ns"),0)}ns)`;
  else if (b === "p2") summary = `A/B=${fmt(nums(lines,"ratio_same_distinct"))}x (same ${fmt(nums(lines,"same_class_ns"),0)}ns, distinct ${fmt(nums(lines,"distinct_class_ns"),0)}ns)`;
  else if (b === "p3") summary = `single-threaded ${fmt(nums(lines,"ns_per_alloc"),0)} ns/alloc`;
  else if (b === "p4") summary = `4w/1w=${fmt(nums(lines,"ratio_4w_1w"))}x (w1 ${fmt(nums(lines,"w1_ns").map((v)=>v/1e3),1)}us/claim)`;
  else if (b === "p5") summary = `4w/1w=${fmt(nums(lines,"ratio_4w_1w"))}x (w1 ${fmt(nums(lines,"w1_ns"),0)}ns/free, w4 ${fmt(nums(lines,"w4_ns"),0)}ns/free)`;
  else if (b === "p6") summary = `REGION_CTR deltas/lifecycle: [${lines.map((l) => l.deltas.join(",")).join(" | ")}] total new regions: ${med(nums(lines,"total_new_regions"))}`;
  else if (b === "p7") summary = `owned/shared=${fmt(nums(lines,"ratio_owned_shared"),3)} (owned ${fmt(nums(lines,"owned_ns"),0)}ns, shared ${fmt(nums(lines,"shared_ns"),0)}ns)`;
  else if (b === "p8") summary = `4w/1w=${fmt(nums(lines,"ratio_4w_1w"))}x (w1 ${fmt(nums(lines,"w1_ns").map((v)=>v/1e3),1)}us/alloc, w4 ${fmt(nums(lines,"w4_ns").map((v)=>v/1e3),1)}us/alloc)`;
  rows.push([t, summary]);
}
console.log("\n===== ALLOCATOR BENCHMARKS (median [min..max] of 3 runs; shared 4-core box — ratios, not absolutes) =====");
for (const [t, s] of rows) console.log(t.padEnd(24), s);
' "$OUT"
