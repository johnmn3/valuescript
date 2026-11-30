#!/usr/bin/env python3
"""L14 C17 (G5) — a Durable Object's pages live in its SQLite storage (VSv1's SQLite page pool and Durable Object tier).
progs/do_pages.vs behind vs/hosts/cloudflare/do.mjs in local `workerd` with on-disk, SQLite-backed storage:
  * GET /write builds a 10,000-entry map and saves every page of the object's slab and the map's slot to its SQLite;
  * workerd restarts on the same storage directory; GET /read reads the map back equal through the sql tier, pages
    faulted in and adopted (adoptions > 0);
  * the plan's 64-page bound (GET /bound; L14 unit 7): under vs.tier/working-set! (:memory mode — the object's wasm memory
    never shrinks, so the bound is logical: adopted pages past it written back and released, their regions reused) the map
    reads back equal with the adopted pages resident <= 64 and the regions claimed <= 64 + 4; under a 4-page bound the
    policy evicts, reloads and reuses (vs.base.net.pages/kstat-tier, the plan's rt-kstat-tier — claimed regions, not memory bytes).
"""
import re
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("workerd")


def serve(out, port):
    w = hostlib.Workerd(hostlib.capnp(out, port, do=True, outbound=True), port, out)
    C.check("workerd is serving (on-disk Durable Object storage)", w.wait_ready(), w.stderr_text())
    return w


def main():
    out = tempfile.mkdtemp(prefix="vs-do-pages-")
    w = None
    try:
        hostlib.build_cf(os.path.join(hostlib.progs("workerd"), "do_pages.vs"), out)
        port = hostlib.free_port()
        w = serve(out, port)
        st, h, body = hostlib.http(port, "/write", timeout=300)
        C.check("GET /write saves the slab's pages and the map's slot to SQLite", st == 200 and body.startswith("wrote ")
                and body[6:].isdigit() and int(body[6:]) > 1, (st, body[:300], w.stderr_text()[-400:]))
        st, h, body = hostlib.http(port, "/store-put", timeout=120)
        C.check("GET /store-put writes one text through the sql page store (vs.host sql)", (st, body) == (200, "put"),
                (st, body[:300], w.stderr_text()[-400:]))
        w.stop()
        w = serve(out, port)
        st, h, body = hostlib.http(port, "/store-get", timeout=120)
        C.check("after a restart the sql page store reads it back from the object's SQLite", (st, body) == (200, "got:hello-sqlite"),
                (st, body[:300], w.stderr_text()[-400:]))
        st, h, body = hostlib.http(port, "/read", timeout=300)
        ok = st == 200 and body.startswith("read:equal adoptions:")
        C.check("after a restart the object reads the 10,000-entry map back equal through its SQLite pages", ok,
                (st, body[:300], w.stderr_text()[-400:]))
        C.check("  ... each page it needed faulted in and adopted (adoptions > 0)", ok and int(body.split(":")[-1]) > 0, body[:200])
        st, h, body = hostlib.http(port, "/bound", timeout=300)
        C.check("the 64-page working-set bound holds in the object (adopted pages resident <= 64, regions claimed <= 64 + 4)",
                st == 200 and body.startswith("bounded "), (st, body[:300]))
        m = re.search(r"evict:(\d+) reloads:(\d+) reuses:(\d+) resident4:(\d+) equal:(\w+)", body)
        C.check("  ... under a 4-page bound the policy evicts, reloads and reuses regions, and the map reads equal (L14 unit 7)",
                bool(m) and int(m.group(1)) > 0 and int(m.group(2)) > 0 and int(m.group(3)) > 0 and int(m.group(4)) <= 4
                and m.group(5) == "true", body[:300])
        # M4 (the unit-7 audit): the map's page count stated (the 64-page leg evicts only past 64 pages), and a read a hundred
        # keys at a time under the 4-page bound, unpinned, so regions are reused during the read
        pm = re.search(r"pages:(\d+) evictions64:(\d+)", body)
        print("  receipt: the map spans %s pages; the 64-page leg evicted %s" % (pm.group(1) if pm else "?", pm.group(2) if pm else "?"))
        # N-E (the round-2 audit): not vacuous — a map of 64 pages or fewer never meets the 64-page bound, so the leg FAILS saying so
        C.check("  ... the 64-page bound is exercised: the map spans more than 64 pages (it spans %s) and the 64-page leg evicts"
                % (pm.group(1) if pm else "?"), bool(pm) and int(pm.group(1)) > 64 and int(pm.group(2)) > 0, body[:300])
        am = re.search(r"across:(\w+) across-reuses:(\d+) across-evictions:(\d+) across-resident:(\d+)", body)
        C.check("  ... read a hundred keys at a time under the 4-page bound, no program pin (the root re-read per hundred): regions reused during the "
                "read, every key equal", bool(am) and am.group(1) == "true" and int(am.group(2)) > 0 and int(am.group(3)) > 0
                and int(am.group(4)) <= 4, body[:400])
    finally:
        if w:
            w.stop()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
