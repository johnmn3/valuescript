#!/usr/bin/env python3
"""L18 C3 — a .vs Ring handler answers HTTP behind node:http, one live instance (HOST-03).

VSv1 contract: `vs.http.server` (1b37d45e:src/vs/stdlib/http/server.js): a Ring handler takes a request map and
answers {:status :headers :body}. Runs progs/ring_hello.vs under vs-serve-node.mjs: GET /x -> 200 `hi /x` + header;
POST echoes its body; 1,000 sequential requests are answered by ONE instance (its atom's x-count reaches 1,000 and the
program printed its startup line once).
"""
import os
import re
import sys
import time
import urllib.request

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("node")
SERVE = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "node", "vs-serve-node.mjs")


def main():
    wasm = hostlib.compile_vs(os.path.join(hostlib.progs("shared"), "ring_hello.vs"))
    h = hostlib.Proc(["node", "--no-warnings", SERVE, wasm])
    try:
        port = None
        for _ in range(100):
            m = re.search(r"listening on http://127\.0\.0\.1:(\d+)", h.stderr_text())
            if m:
                port = int(m.group(1))
                break
            import time
            time.sleep(0.1)
        C.check("the host is listening", port is not None, h.stderr_text())
        base = "http://127.0.0.1:%d" % port
        r = urllib.request.urlopen(base + "/x", timeout=30)
        body = r.read().decode()
        C.check("GET /x -> 200", r.status == 200, r.status)
        C.check("GET /x body is `hi /x`", body == "hi /x", body)
        C.check("GET /x content-type header", r.headers.get("content-type") == "text/plain", r.headers.get("content-type"))
        p = urllib.request.Request(base + "/echo", data="posted body é".encode(), method="POST")
        r = urllib.request.urlopen(p, timeout=30)
        C.check("POST echoes its body", r.read().decode() == "posted body é")
        t0 = time.monotonic()
        r = urllib.request.urlopen(base + "/sleep/300", timeout=30)
        took = time.monotonic() - t0
        C.check("GET /sleep/300 waits through the host's timer and answers `slept 300`", r.read().decode() == "slept 300" and took >= 0.25, took)
        last = None
        for i in range(1000):
            r = urllib.request.urlopen(base + "/n%d" % i, timeout=30)
            last = r.headers.get("x-count")
            r.read()
        C.check("1,000 sequential requests answered by one instance (x-count)", last == "1003", last)
        C.check("the program printed its startup line once", h.lines.count("ring-hello up") == 1, h.lines)
        raw = bytes(range(256))
        r = urllib.request.urlopen(urllib.request.Request(base + "/echo", data=raw, method="POST",
                                                          headers={"Content-Type": "application/octet-stream"}), timeout=30)
        got = r.read()
        C.check("a binary POST (bytes 0..255) comes back byte for byte", got == raw, got[:40])
    finally:
        h.stop()
    C.done()


main()
