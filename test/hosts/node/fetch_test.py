#!/usr/bin/env python3
"""L18 C4 — vs.host/fetch answers {:status :headers :body} on Node (HOST-04).

VSv1 contract: `vs.fetch` (1b37d45e:src/vs/stdlib/fetch.js). Runs progs/fetch.vs under vs-serve-node.mjs against a local
HTTP fixture (GET, POST, a 404) and a refused port, which answers {:error …} and does not trap.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import fixture
import hostlib

C = hostlib.Checks("node")
SERVE = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "node", "vs-serve-node.mjs")


def main():
    srv, port = fixture.start()
    refused = fixture.refused_port()
    wasm = hostlib.compile_vs(os.path.join(hostlib.progs("shared"), "fetch.vs"))
    h = hostlib.Proc(["node", "--no-warnings", SERVE, "--env", "FIXTURE_PORT=%d" % port, "--env", "REFUSED_PORT=%d" % refused, wasm])
    try:
        lines = [h.wait_line(120, i) for i in range(6)]
        C.check("GET: status, one header, the body", lines[0] == "get:200|yes|fixture body", (lines, h.stderr_text()))
        C.check("POST: the body comes back", lines[1] == "post:200|posted body", lines[1])
        C.check("a 404 is a response", lines[2] == "missing:404", lines[2])
        C.check("a refused port answers {:error …}, not a trap", lines[3] == "refused:error|false", (lines[3], h.stderr_text()))
        C.check("U1: :as :bytes answers the 256 byte values as a binary", lines[4] == "bytes-get:200|true|256|true", (lines[4], h.stderr_text()))
        C.check("U1: a binary body goes as its bytes and comes back a binary", lines[5] == "bytes-post:200|true|256|true", (lines[5], h.stderr_text()))
    finally:
        h.stop()
        srv.shutdown()
    C.done()


main()
