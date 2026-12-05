#!/usr/bin/env python3
"""G1 H1 on Node, G3 H4: the `ws` family served by vs-serve-node.mjs (RFC 6455 over node:http's upgrade socket) to the
unchanged program test/hosts/workerd/progs/ws_hub.vs (its hub role: VS_HOST is node):
  * two clients on one tag, a third on another; POST /publish reaches the two (send-tag answers 2) in under 1 s each
    (the time printed), nothing reaches the third;
  * a socket's message reaches the program's loop (ping -> pong on that socket; any other text echoed);
  * a client's close reaches the program (ws-close: /closes -> 1); the tag then reaches one socket;
  * an upgrade the program answers with an ordinary response (an unknown path) gets that response on the raw socket;
  * H4: `random bytes 16` is 32 hex digits, two draws differ.
"""
import os
import re
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("node")
SERVE = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "node", "vs-serve-node.mjs")


def main():
    h = None
    try:
        wasm = hostlib.compile_vs(os.path.join(hostlib.progs("workerd"), "ws_hub.vs"))
        h = hostlib.Proc(["node", "--no-warnings", SERVE, wasm])
        port = None
        for _ in range(300):
            m = re.search(r"listening on http://127\.0\.0\.1:(\d+)", h.stderr_text())
            if m:
                port = int(m.group(1))
                break
            time.sleep(0.1)
        C.check("the host is listening", port is not None, h.stderr_text())
        r1, r2 = hostlib.http(port, "/random"), hostlib.http(port, "/random")
        C.check("H4: `random bytes 16` is 32 hex digits, two draws differ",
                r1[0] == 200 and len(r1[2]) == 32 and all(c in "0123456789abcdef" for c in r1[2]) and r1[2] != r2[2], (r1, r2))
        a, b = hostlib.WsClient(port, "/watch?topic=a1"), hostlib.WsClient(port, "/watch?topic=a1")
        other = hostlib.WsClient(port, "/watch?topic=zz")
        C.check("H1: three upgrades accepted: 101", (a.status, b.status, other.status) == (101, 101, 101),
                (a.status, b.status, other.status, h.stderr_text()[-400:]))
        times, got = [], []
        for i in range(5):
            t0 = time.monotonic()
            st, _, body = hostlib.http(port, "/publish?topic=a1", method="POST", body="root-changed %d" % i)
            ra, rb = a.recv(5), b.recv(5)
            times.append((time.monotonic() - t0) * 1000.0)
            got.append((st, body, ra, rb))
        ok = all(g == (200, "2", "root-changed %d" % i, "root-changed %d" % i) for i, g in enumerate(got))
        sys.stdout.write("  push: publish -> both sockets received, ms: %s (max %.1f)\n" % (
            " ".join("%.1f" % t for t in times), max(times)))
        C.check("H1: a publish reaches both sockets of the tag (send-tag answers 2), each in under 1 s",
                ok and max(times) < 1000.0, (got, times))
        C.check("H1: a socket of another tag received nothing", other.recv(0.5) is None)
        a.send("ping")
        C.check("H1: a socket's message reaches the program's loop: ping answers pong on that socket", a.recv(5) == "pong")
        b.send("hello")
        C.check("H1: ... and only on that socket", b.recv(5) == "echo:hello" and a.recv(0.5) is None)
        a.close()
        closes = None
        for _ in range(50):
            closes = hostlib.http(port, "/closes")[2]
            if closes == "1":
                break
            time.sleep(0.1)
        C.check("H1: a client's close reaches the program (ws-close: /closes -> 1)", closes == "1", closes)
        st, _, body = hostlib.http(port, "/publish?topic=a1", method="POST", body="after")
        C.check("H1: after a's close the tag reaches one socket", (st, body) == (200, "1") and b.recv(5) == "after", (st, body))
        n = hostlib.WsClient(port, "/nowhere")
        C.check("H1: an upgrade the program answers with an ordinary response gets it (404) on the raw socket",
                n.status == 404, n.status)
        b.close()
        other.close()
    except Exception as e:
        C.check("the run completed", False, "%s: %s" % (type(e).__name__, e))
    finally:
        if h:
            h.stop()
    C.done()


if __name__ == "__main__":
    main()
