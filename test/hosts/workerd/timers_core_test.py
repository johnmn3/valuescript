#!/usr/bin/env python3
"""L15 C24 — the core's task loop in a Cloudflare Worker (local workerd): progs/timers_core.vs answers GET /timers with its
cases, the loop's wait the wrapper's `timer` op (a JSPI-suspending wait). Needs a builder carrying core.vs THE TASK LOOP
(f283a35 and on). Round 3: the throw report is read from the Worker's log; the wrapper's `timer count` proves the
waits were its own; no exit hook (the program serves)."""
import os
import shutil
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import timers_core

C = hostlib.Checks("workerd")


def main():
    out = tempfile.mkdtemp(prefix="vs-timers-")
    w = None
    try:
        hostlib.build_cf(timers_core.program(hostlib), out)
        port = hostlib.free_port()
        w = hostlib.Workerd(hostlib.capnp(out, port), port, out)
        C.check("workerd is serving", w.wait_ready(), w.stderr_text())
        st, h, body = hostlib.http(port, "/timers")
        C.check("GET /timers -> 200", st == 200, (st, body, w.stderr_text()[-400:]))
        # the program's stdout is the Worker's log (wasi.mjs: console.log), which workerd writes to its own output
        log = w.stderr_text() + "\n" + "\n".join(w.lines)
        timers_core.check(C, body.split("\n"), "cloudflare-worker", w.stderr_text()[-400:], report_text=log,
                          exit_hook=False)
    finally:
        if w:
            w.stop()
        shutil.rmtree(out, ignore_errors=True)
    C.done()


main()
