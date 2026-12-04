#!/usr/bin/env python3
"""L18 C8 — a Cloudflare Worker answers through a VSv2 program; one live instance per isolate (HOST-08).

VSv1: a Worker answered through its generated cf_entry_vs_artifact.mjs. Here progs/ring_hello.vs
(C3's program, unchanged) runs behind vs/hosts/cloudflare/worker.mjs in local `workerd`: GET /x -> 200 `hi /x`; 100
requests -> the wrapper's `x-instantiations` header reads 1 and the program's own x-count reaches 100. L18 r2: a binary
POST (bytes 0..255) comes back byte for byte (M7); a program that traps (GET /trap) is answered 500 naming the trap and the
next request is served by a fresh program (M3); with VS_HOST_DEBUG unbound the wrapper adds no x-* header (M4).
"""
import os
import shutil
import sys
import tempfile
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("workerd")


def main():
    out = tempfile.mkdtemp(prefix="vs-worker-")
    w = None
    try:
        hostlib.build_cf(os.path.join(hostlib.progs("shared"), "ring_hello.vs"), out)
        port = hostlib.free_port()
        w = hostlib.Workerd(hostlib.capnp(out, port), port, out)
        C.check("workerd is serving", w.wait_ready(), w.stderr_text())
        st, h, body = hostlib.http(port, "/x")
        C.check("GET /x -> 200", st == 200, (st, body, w.stderr_text()))
        C.check("GET /x body is `hi /x`", body == "hi /x", body)
        C.check("the program's header comes through", h.get("x-count") == "1", h)
        st, h, body = hostlib.http(port, "/echo", "POST", "posted body")
        C.check("POST echoes its body", body == "posted body", body)
        t0 = time.monotonic()
        st, h, body = hostlib.http(port, "/sleep/300")
        C.check("GET /sleep/300 waits through the host's timer and answers `slept 300`", body == "slept 300" and time.monotonic() - t0 >= 0.25, (body, time.monotonic() - t0))
        raw = bytes(range(256))
        st, h, data = hostlib.http_bytes(port, "/echo", "POST", raw, {"Content-Type": "application/octet-stream"})
        C.check("a binary POST (bytes 0..255) comes back byte for byte", st == 200 and data == raw, (st, data[:40]))
        st, h, data = hostlib.http_bytes(port, "/echo", "POST", "é\u0000 text".encode(), {"Content-Type": "text/plain"})
        C.check("a text POST with a non-ASCII character and a NUL comes back byte for byte", data == "é\u0000 text".encode(), data)
        last = None
        for i in range(95):
            st, h, body = hostlib.http(port, "/n%d" % i)
        C.check("100 requests: the instantiations counter reads 1", h.get("x-instantiations") == "1", h)
        C.check("100 requests: one live program (x-count reaches 100)", h.get("x-count") == "100", h)
        st, h, body = hostlib.http(port, "/trap")
        C.check("a trapped program is answered 500 with a body naming the trap", st == 500 and "trapped" in body, (st, body))
        st, h, body = hostlib.http(port, "/after-trap")
        C.check("the next request is served by a fresh program (x-instantiations 2, x-count 1)",
                st == 200 and body == "hi /after-trap" and h.get("x-instantiations") == "2" and h.get("x-count") == "1", (st, body, h, w.stderr_text()[-400:]))
        w.stop()
        quiet = hostlib.Workerd(hostlib.capnp(out, port, debug=False), port, out)
        w = quiet
        C.check("workerd is serving (VS_HOST_DEBUG not bound)", quiet.wait_ready(), quiet.stderr_text())
        st, h, body = hostlib.http(port, "/x")
        C.check("without VS_HOST_DEBUG the response carries no x-instantiations / x-memory-bytes",
                st == 200 and "x-instantiations" not in h and "x-memory-bytes" not in h, h)
        st, h, body = hostlib.http(port, "/trap")
        C.check("without VS_HOST_DEBUG a trapped program is answered 500 with a generic body (no trap message to the client)",
                st == 500 and body == "vs program failed\n" and "trapped" not in body, (st, body))
        st, h, body = hostlib.http(port, "/after-trap")
        C.check("and the next request is served by a fresh program", st == 200 and body == "hi /after-trap", (st, body))
    finally:
        if w:
            w.stop()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
