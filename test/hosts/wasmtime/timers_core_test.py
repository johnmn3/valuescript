#!/usr/bin/env python3
"""L15 C24 — the core's task loop under the wasmtime host: progs/timers_core.vs (js/setTimeout, nested timers, a microtask
queued from a timer, setInterval/clearInterval, a 50 ms wait) through vs-term --bridge, whose `timer` op is the loop's
wait (vs.host installs it: VS_HOST_OPS carries timer); then under the stock wasmtime CLI, no host, whose wait is WASI
poll_oneoff. Round 3: the host's `timer count` proves the bridge served the waits; the exit hook's line after `done`
(boot.vs $lk_atexit — a gen-1 carries it). Needs a builder carrying core.vs THE TASK LOOP (f283a35 and on)."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import timers_core

C = hostlib.Checks("wasmtime")


def main():
    wasm = hostlib.compile_vs(timers_core.program(hostlib))
    p = hostlib.Proc([hostlib.VS_TERM, "--bridge", wasm])
    try:
        lines = timers_core.read_lines(p)
        timers_core.check(C, lines, "wasmtime", p.stderr_text())
    finally:
        p.stop()
    # no host at all (the stock wasmtime CLI announces nothing): the loop's wait is WASI poll_oneoff
    p = hostlib.Proc(["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", wasm])
    try:
        lines = timers_core.read_lines(p)
        timers_core.check(C, lines, "none", p.stderr_text(), wait_by="poll_oneoff")
    finally:
        p.stop()
    C.done()


main()
