#!/usr/bin/env python3
"""U1 S6 — PUT and GET timed against the sim's blob store (the VS program on
workerd, vs_blobstore) and, for comparison, the retired Python stand-in (blobstore.py), one store at a time.

  blob_store_bench.py --sizes <A3 sizes json> [--n 500] [--py-dir <dir holding the retired blobstore.py>] [--out <json>]

The stand-in is deleted from the tree (U1 S7); --py-dir names a vs/test-hosts that still has it, e.g. a worktree at
6e003086f (`git worktree add <dir> 6e003086f`, then --py-dir <dir>/vs/test-hosts).

The sizes are the median, the 90th percentile and the largest blob broker_sim_test.py's A3 stored (its
BROKER_SIM_A3_SIZES file), read, never assumed. Per store, per size: `n` distinct random blobs PUT then GET (each GET's
bytes checked), once by one client and once by four clients at a time (a pool of four threads over the same requests);
every request a fresh connection, as the drivers' clients make them; each request presigned-shaped
(/bkt/<sha>?X-Amz-…). Each store serves from its own process: the VS store's workerd, the stand-in's Python.
Reported per cell: ms per PUT and per GET, median and p90, and the phase's wall time.
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
import statistics
import subprocess
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import vs_blobstore

# the retired stand-in, served from its own process (so its threads do not share the GIL with the bench's clients)
PY_SERVER = """
import sys
sys.path.insert(0, sys.argv[1])
import blobstore
srv, port = blobstore.start()
print(port, flush=True)
sys.stdin.read()
srv.shutdown()
"""
SIG = "?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Expires=300&X-Amz-SignedHeaders=host&X-Amz-Signature=bench"


def pick(sizes):
    s = sorted(sizes)
    return {"median": s[(len(s) - 1) // 2], "p90": s[min(len(s) - 1, int(0.9 * (len(s) - 1) + 0.5))], "max": s[-1]}


def q(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(p * (len(xs) - 1) + 0.5))]


def one(port, method, key, body=None):
    t = time.perf_counter()
    st, h, data = hostlib.http_bytes(port, "/bkt/" + key + SIG, method, body)
    return (time.perf_counter() - t) * 1000.0, st, data, h.get("x-instantiations")


def phase(port, method, blobs, workers):
    """every blob through `method`: ([ms …], wall ms, failures)"""
    t = time.perf_counter()
    if workers == 1:
        rs = [one(port, method, k, b if method == "PUT" else None) for k, b in blobs]
    else:
        with concurrent.futures.ThreadPoolExecutor(workers) as ex:
            rs = list(ex.map(lambda kb: one(port, method, kb[0], kb[1] if method == "PUT" else None), blobs))
    wall = (time.perf_counter() - t) * 1000.0
    bad = [{"method": method, "status": st, "bytes": len(data), "equal": data == b, "instantiations": inst,
            "body": data[:200].decode("utf-8", "replace") if st != 200 else ""}
           for (ms, st, data, inst), (k, b) in zip(rs, blobs) if st != 200 or (method == "GET" and data != b)]
    return [r[0] for r in rs], wall, bad


def bench(name, port, sizes, n):
    rows = []
    for label, size in sizes.items():
        for workers in (1, 4):
            blobs = []
            for _ in range(n):
                b = os.urandom(size)
                blobs.append((hashlib.sha256(b).hexdigest(), b))
            put, put_wall, put_bad = phase(port, "PUT", blobs, workers)
            get, get_wall, get_bad = phase(port, "GET", blobs, workers)
            row = {"store": name, "size": label, "bytes": size, "clients": workers, "n": n,
                   "put_median_ms": round(statistics.median(put), 2), "put_p90_ms": round(q(put, 0.9), 2),
                   "get_median_ms": round(statistics.median(get), 2), "get_p90_ms": round(q(get, 0.9), 2),
                   "put_wall_ms": round(put_wall), "get_wall_ms": round(get_wall), "failures": len(put_bad) + len(get_bad),
                   "failed": (put_bad + get_bad)[:5]}
            rows.append(row)
            print(json.dumps(row))
            sys.stdout.flush()
    return rows


def warm(port):
    for i in range(20):
        b = b"warm %d" % i
        k = hashlib.sha256(b).hexdigest()
        hostlib.http_bytes(port, "/bkt/" + k + SIG, "PUT", b)
        hostlib.http_bytes(port, "/bkt/" + k + SIG, "GET")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sizes", required=True)
    ap.add_argument("--n", type=int, default=500)
    ap.add_argument("--py-dir")
    ap.add_argument("--out")
    a = ap.parse_args()
    sizes = pick(json.load(open(a.sizes)))
    print("SIZES %s (from %s)" % (json.dumps(sizes), a.sizes))
    rows = []
    if a.py_dir:
        p = subprocess.Popen([sys.executable, "-c", PY_SERVER, a.py_dir], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        try:
            port = int(p.stdout.readline())
            warm(port)
            rows += bench("python", port, sizes, a.n)
        finally:
            p.stdin.close()
            p.wait(30)
    srv, port = vs_blobstore.start()
    try:
        warm(port)
        rows += bench("vs", port, sizes, a.n)
    finally:
        srv.shutdown()
    if a.out:
        with open(a.out, "w") as f:
            json.dump({"sizes": sizes, "rows": rows}, f, indent=1)
    print("BLOB-STORE-BENCH: rows=%d failures=%d" % (len(rows), sum(r["failures"] for r in rows)))


main()
