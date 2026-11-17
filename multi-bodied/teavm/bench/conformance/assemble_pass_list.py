#!/usr/bin/env python3
"""Assemble a consolidated pass list from chunk outputs, in ns-list order.
Usage: assemble_pass_list.py <chunks-dir> <ns-list.txt> <out-file> <seat-label>
Extracts CONFORM / LOADFAIL / DETAIL lines from chunk-NN.out.txt files,
ordered by the master ns list; verifies every ns is accounted exactly once.
"""
import re, sys, glob, os

chunks_dir, ns_list_path, out_path, seat = sys.argv[1:5]
ns_list = [l.strip() for l in open(ns_list_path) if l.strip()]
by_ns = {}
for f in sorted(glob.glob(os.path.join(chunks_dir, "chunk-*.out.txt"))):
    cur = None
    for line in open(f, errors="replace"):
        line = line.rstrip("\n")
        m = re.match(r"^(CONFORM|LOADFAIL) (\S+)", line)
        if m:
            cur = m.group(2)
            by_ns.setdefault(cur, []).append(line)
        elif line.startswith("DETAIL ") and cur:
            by_ns[cur].append(line)
missing = [n for n in ns_list if n not in by_ns]
extra = [n for n in by_ns if n not in ns_list]
conform = sum(1 for n in ns_list if any(l.startswith("CONFORM ") for l in by_ns.get(n, [])))
loadfail = sum(1 for n in ns_list if any(l.startswith("LOADFAIL") for l in by_ns.get(n, [])))
fails = sum(int(m.group(1)) for n in ns_list for l in by_ns.get(n, [])
            if (m := re.search(r" fail=(\d+)", l)) and l.startswith("CONFORM "))
errors = sum(int(m.group(1)) for n in ns_list for l in by_ns.get(n, [])
             if (m := re.search(r" error=(\d+)", l)) and l.startswith("CONFORM "))
with open(out_path, "w") as out:
    out.write(f"# {seat} pass list — assembled from chunked runs, ns-list order\n")
    out.write(f"# namespaces={len(ns_list)} conform={conform} loadfail={loadfail} "
              f"missing={len(missing)} total-fail={fails} total-error={errors}\n")
    for n in ns_list:
        for l in by_ns.get(n, [f"MISSING {n}"]):
            out.write(l + "\n")
print(f"ns={len(ns_list)} conform={conform} loadfail={loadfail} missing={missing} extra={extra} fail={fails} error={errors}")
sys.exit(1 if missing or extra else 0)
