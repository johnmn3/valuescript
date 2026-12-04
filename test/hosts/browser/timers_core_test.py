#!/usr/bin/env python3
"""L15 C24 — the core's task loop in the browser: progs/timers_core.vs in the DOM page host (vs/term/hosts/browser/dom.html,
the program in its Web Worker, ?worker=1), headless Chromium. The page announces VS_HOST=browser-page with `timer` among VS_HOST_OPS, so the
loop's wait is vs.host's `timer` op (dom.js hostOps.timer: one setTimeout, answered on fd 0); a clock-only poll_oneoff there would be
Atomics.wait. A vs.dom page has no file edge (dom.js posts its Worker `file: false`), so the program prints its lines to
stdout, and dom.js writes the program's stdout to the page's console (its `text` channel, one console.log a chunk): the
lines, the throw report and the exit hook's `exit-hook:drained` after `done` are all read there, from Chromium's
--enable-logging=stderr, to a file. The page is served by src/term/hosts/browser/serve.vs on the native launcher's host
(vs-aot --host), as src/term/test/browser_test.cjs serves it (serve.py was deleted with 2712bdb7d22). Needs Chromium
(CHROMIUM, default the Playwright build under /opt/pw-browsers) and a builder carrying core.vs THE TASK LOOP."""
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib
import timers_core

C = hostlib.Checks("browser")
ROOT = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "browser")
SERVE = os.path.join(ROOT, "serve.vs")
AOT = os.environ.get("VS_AOT") or os.path.join(hostlib.VSROOT, "src", "engine", "aot", "out", "vs-aot")
# one console message from dom.js in Chromium's log: `…:INFO:CONSOLE:<line>] "<text>", source: <url>/dom.js (<line>)`,
# its text running over as many log lines as it holds
CONSOLE = re.compile(r':INFO:CONSOLE:\d+\] "(.*?)", source: \S*/dom\.js \(\d+\)', re.S)
EXITED = re.compile(r"\[exit -?\d+\]")


def chromium():
    c = os.environ.get("CHROMIUM") or next(iter(sorted(glob.glob("/opt/pw-browsers/chromium-*/chrome-linux*/chrome"))), None)
    if not c or not os.path.exists(c):
        raise RuntimeError("no Chromium: set CHROMIUM")
    return c


def console_lines(path):
    """the program's stdout as dom.js printed it to the page's console: its messages' texts joined in order, split at
    line ends (a chunk of the program's stdout is one message, and a line may span two). The page's own `[exit <code>]`
    (dom.js `exited`) is the host's report of the exit, not the program's output, and is left out"""
    text = open(path, "rb").read().decode("utf-8", "replace")
    msgs = [m.group(1) for m in CONSOLE.finditer(text) if not EXITED.fullmatch(m.group(1))]
    return [l for l in "".join(msgs).split("\n") if l]


def main():
    wasm = hostlib.compile_vs(timers_core.program(hostlib))
    serve = hostlib.compile_vs(SERVE)
    tmp = tempfile.mkdtemp(prefix="vs-timers-browser-")
    port = hostlib.free_port()
    srv = hostlib.Proc([AOT, "--host", "--inherit-env", "--dir", "/::/", serve, ROOT, wasm, str(port)])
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
            lines = console_lines(console)
            if "done" in lines and td is None:
                td = time.time()
            if timers_core.EXIT_LINE in lines or (td is not None and time.time() - td > 10):
                break
            time.sleep(0.2)
        C.check("the page's program printed its answers to the page's console", "done" in lines, (lines[-6:],))
        log = open(console, "rb").read().decode("utf-8", "replace")
        timers_core.check(C, lines, "browser-page", "", report_text=log)
    finally:
        if br:
            br.kill()
            br.wait()
        srv.stop()
        shutil.rmtree(tmp, ignore_errors=True)
    C.done()


main()
