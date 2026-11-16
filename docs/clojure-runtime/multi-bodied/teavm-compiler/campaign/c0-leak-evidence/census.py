#!/usr/bin/env python3
"""Heap snapshot census v2: parse .heapsnapshot flat arrays via numpy.
Usage: census.py <snapshot> <out.csv> [topn]"""
import sys, json, mmap, re
import numpy as np
from collections import defaultdict

path, out_csv = sys.argv[1], sys.argv[2]
topn = int(sys.argv[3]) if len(sys.argv) > 3 else 40

with open(path, "rb") as f:
    mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    head = mm[:6000].decode("utf-8", "replace")
    node_fields = re.search(r'"node_fields":\[(.*?)\]', head).group(1).replace('"', '').split(',')
    edge_fields = re.search(r'"edge_fields":\[(.*?)\]', head).group(1).replace('"', '').split(',')
    node_types = re.search(r'"node_types":\[\[(.*?)\]', head).group(1).replace('"', '').split(',')
    nf, ef = len(node_fields), len(edge_fields)
    npos = mm.find(b'"nodes":')
    epos = mm.find(b'"edges":', npos)
    spos = mm.find(b'"strings":', epos)
    nodes = np.fromstring(mm[npos + 9:epos - 2], dtype=np.int64, sep=",").reshape(-1, nf)
    strings, _ = json.JSONDecoder().raw_decode(mm[spos + 10:].decode("utf-8"))

fi = {name: i for i, name in enumerate(node_fields)}
types = nodes[:, fi["type"]]; names = nodes[:, fi["name"]]
sizes = nodes[:, fi["self_size"]]
print(f"nodes={len(nodes)} total_self={sizes.sum()} bytes ({sizes.sum()/1048576:.1f} MB)")
agg = defaultdict(lambda: [0, 0])
for t, n, s in zip(types.tolist(), names.tolist(), sizes.tolist()):
    a = agg[(t, n)]; a[0] += 1; a[1] += s
rows = []
for (t, n), (c, b) in agg.items():
    rows.append((node_types[t] if t < len(node_types) else str(t),
                 strings[n] if n < len(strings) else f"str#{n}", c, b))
rows.sort(key=lambda r: -r[3])
with open(out_csv, "w") as fh:
    fh.write("type,name,count,self_bytes\n")
    for ty, nm, c, b in rows:
        fh.write(f"{ty},{json.dumps(nm)},{c},{b}\n")
print(f"distinct (type,name) = {len(rows)}; census -> {out_csv}")
print("--- TOP BY BYTES ---")
for ty, nm, c, b in rows[:topn]:
    print(f"{b:>12} B  {c:>9} x  [{ty}] {nm[:90]}")
print("--- TOP BY COUNT ---")
for ty, nm, c, b in sorted(rows, key=lambda r: -r[2])[:topn]:
    print(f"{c:>9} x  {b:>12} B  [{ty}] {nm[:90]}")
