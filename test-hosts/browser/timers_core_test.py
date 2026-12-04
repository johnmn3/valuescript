#!/usr/bin/env python3
"""L15 C24 — the core's task loop in the browser: progs/timers_core.vs in the DOM page host (vs/term/hosts/browser/dom.html,
the program in its Web Worker, ?worker=1), headless Chromium. The page announces VS_HOST=browser-page with `timer` among VS_HOST_OPS, so the
loop's wait is vs.host's `timer` op (dom.js hostOps.timer: one setTimeout, answered on fd 0); a clock-only poll_oneoff there would be
Atomics.wait. The page's file edge (serve.vs --file) carries the answers back: the program writes its lines to the one
preopened file, which the server saves to disk. The server is term/hosts/browser/serve.vs on the native launcher's host
(vs-aot --host), as term/test/browser_test.cjs runs it: serve.py was deleted with 2712bdb7d22. Round 3: the page's `timer count` proves the waits were its own; the throw
report is read from the page's console (dom.js prints the program's stdout there; Chromium's --enable-logging=stderr, to a
file); the exit hook rewrites the file with `exit-hook:drained` after `done`. Needs Chromium (CHROMIUM, default the Playwright build under /opt/pw-browsers)
and a builder carrying core.vs THE TASK LOOP."""
import glob
import os
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import timers_core

C = hostlib.Checks("browser")
ROOT = os.path.join(hostlib.VSROOT, "term", "hosts", "browser")
SERVE = os.path.join(ROOT, "serve.vs")
AOT = os.environ.get("VS_AOT") or os.path.join(hostlib.VSROOT, "spike", "chicory-selfhost", "aot", "out", "vs-aot")


def chromium():
    c = os.environ.get("CHROMIUM") or next(iter(sorted(glob.glob("/opt/pw-browsers/chromium-*/chrome-linux*/chrome"))), None)
    if not c or not os.path.exists(c):
        raise RuntimeError("no Chromium: set CHROMIUM")
    return c


def main():
    wasm = hostlib.compile_vs(timers_core.program(hostlib))
    serve = hostlib.compile_vs(SERVE)
    tmp = tempfile.mkdtemp(prefix="vs-timers-browser-")
    out = os.path.join(tmp, "timers.txt")
    port = hostlib.free_port()
    srv = hostlib.Proc([AOT, "--host", "--inherit-env", "--dir", "/::/", serve, ROOT, wasm, str(port), "--file", out])
    br = None
    try:
        first = srv.wait_line(60, 0)   # serve.vs prints its URL once it listens
        C.check("the page host's server (serve.vs) is listening", first is not None and "browser host" in first,
                (first, srv.stderr_text()[-400:]))
        console = os.path.join(tmp, "chromium.log")
        with open(console, "wb") as clog:
            br = subprocess.Popen([chromium(), "--headless=new", "--no-sandbox", "--disable-gpu", "--no-first-run",
                                   "--enable-logging=stderr", "--v=0",
                                   "--user-data-dir=" + os.path.join(tmp, "profile"),
                                   "http://127.0.0.1:%d/dom.html?worker=1" % port],
                                  stdout=subprocess.DEVNULL, stderr=clog)
        lines, t0, td = [], time.time(), None
        while time.time() - t0 < 120:
            if os.path.exists(out):
                lines = open(out).read().split("\n")
                if "done" in lines and td is None:
                    td = time.time()
                if timers_core.EXIT_LINE in lines or (td is not None and time.time() - td > 10):
                    break
            time.sleep(0.2)
        C.check("the page's program wrote its answers through the file edge", "done" in lines, (lines,))
        log = open(console, "rb").read().decode("utf-8", "replace")
        timers_core.check(C, [l for l in lines if l], "browser-page", "", report_text=log)
    finally:
        if br:
            br.kill()
            br.wait()
        srv.stop()
        shutil.rmtree(tmp, ignore_errors=True)
    C.done()


main()
