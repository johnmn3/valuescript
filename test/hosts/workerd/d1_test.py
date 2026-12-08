#!/usr/bin/env python3
"""GAPS H3 — the `d1` family: a program reads and writes a D1 database through vs.cf.d1, as a Worker and as a Durable
Object (src/hosts/cloudflare/wasi.mjs `bindingOps` d1: exec, first, batch).

progs/d1_rows.vs behind the Cloudflare wrappers under Miniflare (miniflare_serve.mjs), whose local D1 is SQLite on
disk — bare workerd has no D1 backend. Checks, in the Worker role and then in the object's (GET /do/<route>):
  * /setup: a batch of five statements (drop, create, three inserts) answers one result each, the inserts 1 change;
  * /write: execute answers {changes, last-id} — an insert with a nil parameter (last-id 4), an update of 3 rows;
  * /read: query answers every row keyed by its columns (NULL nil, a BLOB its bytes), query-one a row by parameter,
    query-one of no row nil, first-row an aggregate;
  * /missing: a binding the host does not hold fails the call by name (`no d1 binding NOPE`).
Miniflare is the npm package wrangler 4.152.0 carries (~/.cache/vs-hosts/wrangler-4.152.0, atom.broker's
scripts/wrangler-pinned) or MINIFLARE_INDEX, the path of its dist/src/index.js.
"""
import json
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("workerd-d1")
HERE = os.path.dirname(os.path.realpath(__file__))


def miniflare_index():
    p = os.environ.get("MINIFLARE_INDEX") or os.path.join(
        os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache")), "vs-hosts", "wrangler-4.152.0",
        "node_modules", "miniflare", "dist", "src", "index.js")
    return p if os.path.exists(p) else None


def get(port, path):
    st, _, body = hostlib.http(port, path, timeout=60)
    try:
        return st, json.loads(body)
    except ValueError:
        return st, body


def role(port, prefix, who):
    st, v = get(port, prefix + "/setup")
    C.check("%s: a batch answers one result a statement, each insert 1 change" % who,
            st == 200 and isinstance(v, list) and len(v) == 5 and v[2:] == [1, 1, 1], (st, v))
    st, v = get(port, prefix + "/write")
    C.check("%s: execute answers {changes, last-id}: an insert with a nil parameter (last-id 4), an update of 3 rows" % who,
            st == 200 and isinstance(v, dict) and v.get("insert") == {"changes": 1, "last-id": 4}
            and v.get("update") == {"changes": 3}, (st, v))
    st, v = get(port, prefix + "/read")
    want_all = [{"id": 1, "name": "alice", "n": 4, "b": None}, {"id": 2, "name": "bob", "n": 6, "b": None},
                {"id": 3, "name": "carol", "n": 8, "b": [1, 2, 255]}, {"id": 4, "name": "dave", "n": None, "b": None}]
    ok = st == 200 and isinstance(v, dict)
    C.check("%s: query answers every row keyed by its columns (NULL nil, a BLOB its bytes)" % who,
            ok and v.get("all") == want_all, (st, v))
    C.check("%s: query-one answers the row a parameter selects; of no row, nil" % who,
            ok and v.get("one") == {"id": 2, "name": "bob"} and v.get("none") is None, (st, v))
    C.check("%s: first-row answers an aggregate" % who, ok and v.get("first") == {"c": 4}, (st, v))
    st, v = get(port, prefix + "/missing")
    C.check("%s: a binding the host does not hold fails the call by name" % who,
            st == 200 and isinstance(v, dict) and "no d1 binding NOPE" in str(v.get("error")), (st, v))


def main():
    mf = miniflare_index()
    if not mf:
        C.skip("the d1 family under Miniflare", 12, "no Miniflare (set MINIFLARE_INDEX or install wrangler 4.152.0)")
        C.done()
    out = tempfile.mkdtemp(prefix="vs-d1-")
    p = None
    try:
        built = hostlib.build_cf_cached(os.path.join(hostlib.progs("workerd"), "d1_rows.vs"))
        for f in os.listdir(built):
            shutil.copy(os.path.join(built, f), out)
        port = hostlib.free_port()
        p = hostlib.Proc(["node", os.path.join(HERE, "miniflare_serve.mjs"), mf, out, str(port), os.path.join(out, "state")])
        ready = p.wait_line(timeout=120)
        C.check("Miniflare is serving the bundle with a local D1 binding", ready == "READY", (ready, p.stderr_text()[-600:]))
        if ready == "READY":
            role(port, "", "Worker")
            role(port, "/do", "Durable Object")
    finally:
        if p:
            p.stop()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
