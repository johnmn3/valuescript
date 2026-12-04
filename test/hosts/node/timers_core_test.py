#!/usr/bin/env python3
"""L15 C24 — the core's task loop under the Node host: progs/timers_core.vs under vs-serve-node.mjs, whose `timer` op
(setTimeout) is the loop's wait (vs.host installs it: VS_HOST_OPS carries timer). Needs a builder carrying core.vs THE TASK
LOOP (f283a35 and on)."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import timers_core

C = hostlib.Checks("node")
SERVE = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "node", "vs-serve-node.mjs")


def main():
    wasm = hostlib.compile_vs(timers_core.program(hostlib))
    p = hostlib.Proc(["node", "--no-warnings", SERVE, wasm])
    try:
        lines = timers_core.read_lines(p)
        timers_core.check(C, lines, "node", p.stderr_text())
    finally:
        p.stop()
    C.done()


main()
