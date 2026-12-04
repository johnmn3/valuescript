#!/usr/bin/env python3
"""L18 C2 — the host's timer family under the wasmtime host: a program waits through vs.host/timer-wait, and two timers in
flight at once answer in deadline order (the host's loop never blocks)."""
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("wasmtime")


def main():
    wasm = hostlib.compile_vs(os.path.join(hostlib.progs("wasmtime"), "timer.vs"))
    t0 = time.monotonic()
    p = hostlib.Proc([hostlib.VS_TERM, "--bridge", wasm])
    try:
        a = p.wait_line(120, 0)
        b = p.wait_line(120, 1)
        C.check("a 300 ms wait took at least 250 ms", a == "waited:true", (a, p.stderr_text()))
        C.check("two timers in flight: the shorter answers first", b == "first:fast", (b, p.stderr_text()))
    finally:
        p.stop()
    C.done()


main()
