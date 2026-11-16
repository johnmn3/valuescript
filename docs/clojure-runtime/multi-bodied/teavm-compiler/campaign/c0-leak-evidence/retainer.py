#!/usr/bin/env python3
"""Retainer paths: for sample nodes of named types, BFS over REVERSED edges
to the GC root (node ordinal 0), printing each path with edge labels.
Usage: retainer.py <snapshot> <NameSubstring> <samples> [NameSubstring2 ...]"""
import sys, json, mmap, re
import numpy as np
from collections import deque

path = sys.argv[1]
targets = []
i = 2
while i < len(sys.argv):
    targets.append((sys.argv[i], int(sys.argv[i + 1]))); i += 2

with open(path, "rb") as f:
    mm = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    head = mm[:6000].decode("utf-8", "replace")
    node_fields = re.search(r'"node_fields":\[(.*?)\]', head).group(1).replace('"', '').split(',')
    edge_fields = re.search(r'"edge_fields":\[(.*?)\]', head).group(1).replace('"', '').split(',')
    node_types = re.search(r'"node_types":\[\[(.*?)\]', head).group(1).replace('"', '').split(',')
    edge_types = re.search(r'"edge_types":\[\[(.*?)\]', head).group(1).replace('"', '').split(',')
    nf, ef = len(node_fields), len(edge_fields)
    npos = mm.find(b'"nodes":'); epos = mm.find(b'"edges":', npos); spos = mm.find(b'"strings":', epos)
    nodes = np.fromstring(mm[npos + 9:epos - 2], dtype=np.int64, sep=",").reshape(-1, nf)
    edges = np.fromstring(mm[epos + 9:spos - 2], dtype=np.int64, sep=",").reshape(-1, ef)
    strings, _ = json.JSONDecoder().raw_decode(mm[spos + 10:].decode("utf-8"))

fi = {n: k for k, n in enumerate(node_fields)}
ei = {n: k for k, n in enumerate(edge_fields)}
N = len(nodes)
types = nodes[:, fi["type"]]; names = nodes[:, fi["name"]]
sizes = nodes[:, fi["self_size"]]; ecounts = nodes[:, fi["edge_count"]]
ids = nodes[:, fi["id"]]

def nlabel(o):
    t = node_types[types[o]] if types[o] < len(node_types) else str(types[o])
    nm = strings[names[o]] if names[o] < len(strings) else f"str#{names[o]}"
    return f"[{t}] {nm} (id={ids[o]}, self={sizes[o]}B)"

# edge start offsets per node
estart = np.zeros(N + 1, dtype=np.int64)
np.cumsum(ecounts, out=estart[1:])
eto = edges[:, ei["to_node"]] // nf  # to_node is in node-field units
etype = edges[:, ei["type"]]; ename = edges[:, ei["name_or_index"]]

# reverse adjacency: for each node, list of (from_node, edge_idx)
rev = [[] for _ in range(N)]
for frm in range(N):
    s, e = estart[frm], estart[frm + 1]
    for k in range(s, e):
        rev[eto[k]].append((frm, k))

def elabel(k):
    t = edge_types[etype[k]] if etype[k] < len(edge_types) else str(etype[k])
    v = ename[k]
    nm = strings[v] if (t not in ("element",) and 0 <= v < len(strings)) else str(v)
    return f"--{t}:{nm}-->"

def path_to_root(start):
    prev = {start: None}
    q = deque([start])
    while q:
        cur = q.popleft()
        if cur == 0:
            break
        for frm, k in rev[cur]:
            if frm not in prev:
                prev[frm] = (cur, k)
                q.append(frm)
    if 0 not in prev:
        return None
    chain = []
    cur = 0
    while cur != start:
        nxt, k = prev[cur]
        chain.append((cur, k, nxt))
        cur = nxt
    chain.reverse()
    out = [nlabel(start)]
    for frm, k, to in chain:
        out.append(f"  {elabel(k)} {nlabel(to)}")
    return out

rng = np.random.default_rng(7)
for substr, nsamp in targets:
    cand = [o for o in range(N) if substr in (strings[names[o]] if names[o] < len(strings) else "")]
    print(f"### {substr}: {len(cand)} nodes; sampling {min(nsamp, len(cand))}")
    if not cand:
        continue
    picks = rng.choice(cand, size=min(nsamp, len(cand)), replace=False)
    for p in picks:
        pth = path_to_root(int(p))
        print(f"-- sample ordinal {p}:")
        if pth is None:
            print("   NO PATH TO ROOT (detached/unreachable in snapshot graph)")
        else:
            for line in pth:
                print("   " + line)
    print()
