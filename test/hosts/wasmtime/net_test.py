#!/usr/bin/env python3
"""L18 C2 — a .vs program listens, accepts, connects, reads and writes TCP under the wasmtime host (HOST-02).

VSv1 contract: `vs.net.*` / `vs.http.server` on Node (1b37d45e:src/vs/stdlib/http/server.js) — a program owns sockets.
Runs progs/echo_server.vs under `vs-term --serve` (a long-lived server: THE INLINER's `serve` row): 3 concurrent clients get their bytes back byte for byte, one of
them a 1 MiB payload; progs/client.vs connects to a Python listener, sends a line and prints the reply.
"""
import hashlib
import os
import socket
import sys
import threading

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("wasmtime")


def echo_client(port, payload, out, key):
    """send everything, half-close, read until EOF (a reader thread, so a big payload cannot deadlock the client)"""
    s = socket.create_connection(("127.0.0.1", port), timeout=120)
    got = bytearray()

    def rd():
        while True:
            d = s.recv(65536)
            if not d:
                return
            got.extend(d)
    t = threading.Thread(target=rd)
    t.start()
    s.sendall(payload)
    s.shutdown(socket.SHUT_WR)
    t.join(120)
    s.close()
    out[key] = bytes(got)


def main():
    srv = hostlib.Proc([hostlib.VS_TERM, "--serve", os.path.join(hostlib.progs("wasmtime"), "echo_server.vs")])
    try:
        line = srv.wait_line(300)
        C.check("echo_server prints its port", line is not None and line.strip().isdigit(), (line, srv.stderr_text()))
        port = int(line)
        big = os.urandom(1 << 20)
        payloads = {"small": b"hello, sockets\n", "binary": bytes(range(256)) * 40, "1MiB": big}
        out = {}
        ts = [threading.Thread(target=echo_client, args=(port, p, out, k)) for k, p in payloads.items()]
        for t in ts:
            t.start()
        for t in ts:
            t.join(180)
        for k, p in payloads.items():
            got = out.get(k, b"")
            C.check("echo %s: %d bytes back byte-for-byte" % (k, len(p)), got == p,
                    "got %d bytes sha %s want sha %s" % (len(got), hashlib.sha256(got).hexdigest()[:12], hashlib.sha256(p).hexdigest()[:12]))
    finally:
        rc = srv.stop()
    # a program connects out: progs/client.vs against a Python listener
    ls = socket.socket()
    ls.bind(("127.0.0.1", 0))
    ls.listen(1)
    cl = hostlib.Proc([hostlib.VS_TERM, "--bridge", "--env", "ECHO_PORT=%d" % ls.getsockname()[1],
                       os.path.join(hostlib.progs("wasmtime"), "client.vs")])
    ls.settimeout(1)
    try:
        c = None
        for _ in range(240):                      # the program may be compiled first (vs-term caches it)
            try:
                c, _addr = ls.accept()
                break
            except socket.timeout:
                if cl.p.poll() is not None:
                    break
        if c is None:
            C.check("client.vs connected to the listener", False, (cl.p.poll(), cl.stderr_text(), cl.lines))
            return C.done()
        c.settimeout(60)
        got = b""
        while not got.endswith(b"\n"):
            d = c.recv(4096)
            if not d:
                break
            got += d
        C.check("client.vs sent its line", got == b"hello from the program\n", got)
        c.sendall(b"pong\n")
        reply = cl.wait_line(120)
        C.check("client.vs printed the reply", reply == "reply:pong", (reply, cl.stderr_text()))
        c.close()
    finally:
        ls.close()
        cl.stop()
    C.done()


main()
