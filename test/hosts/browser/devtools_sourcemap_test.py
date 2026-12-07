#!/usr/bin/env python3
"""A page build debugged in Chromium's DevTools (docs/sourcemap.md §"A page build in DevTools"): progs/devtools_sm.vs
compiled as a page is (`vs compile --debug --sourcemap`, VS_SOURCEMAP_EMBED=1, VS_SOURCEMAP_HYDRATE=1), served by
src/term/hosts/browser/serve.vs on the native launcher's host and run on the page's thread (dom.html, jspi.js), then
driven over the DevTools protocol (Playwright's CDP session on the page, headless Chromium) as the Sources panel drives
it:

  * every `sources` entry of the module's map has its text (`sourcesContent`): the program, the prelude's pieces, the
    core's and eve's files, and `wasm-dsl/…` — the functions no source covers, read back from the module as wasm DSL;
  * a breakpoint at the map's offset for a line of the program (`tick`), of vs.core (`mapv`, core.vs) and of eve
    (`crc32-portable`, crc32.cljc, from the served eve stream) is hit, and the paused offset maps back to that line;
  * a breakpoint on a hydrated body line (`wasm-dsl/…`) of a function no source covers is hit at its offset and maps
    back to that line (breakpoints on the first functions the hydrated text holds; whichever runs first pauses);
  * the paused call stack names its functions (the module's `name` section: `--debug`).

Needs Chromium (CHROMIUM, default the Playwright build under /opt/pw-browsers), Playwright for Python, wasm2wat (wabt)
on PATH and the native launcher (vs-aot)."""
import base64
import bisect
import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("browser")
ROOT = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "browser")
SERVE = os.path.join(ROOT, "serve.vs")
PROG = os.path.join(hostlib.progs("shared"), "devtools_sm.vs")
AOT = os.environ.get("VS_AOT") or os.path.join(hostlib.VSROOT, "src", "engine", "aot", "out", "vs-aot")
B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def chromium():
    c = os.environ.get("CHROMIUM") or next(iter(sorted(glob.glob("/opt/pw-browsers/chromium-*/chrome-linux*/chrome"))), None)
    if not c or not os.path.exists(c):
        raise RuntimeError("no Chromium: set CHROMIUM")
    return c


def compile_page():
    """the program compiled as a page build, cached by hostlib's build hash (its key names the flags)"""
    key = hostlib._build_hash([PROG, os.path.join(hostlib.VSROOT, "toolchain", "attach-sourcemap.vs"),
                               os.path.join(hostlib.VSROOT, "toolchain", "detranspile-wasm.vs")])
    out = os.path.join(hostlib._cache_dir(), "devtools_sm-page-%s.wasm" % key[:16])
    if not os.path.exists(out):
        env = dict(os.environ, VS_SOURCEMAP_EMBED="1", VS_SOURCEMAP_HYDRATE="1")
        r = subprocess.run([os.path.join(hostlib.VSROOT, "bin", "vs"), "compile", "--debug", "--sourcemap", PROG, "-o", out],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
        if r.returncode != 0 or not os.path.exists(out):
            raise RuntimeError("vs compile --debug --sourcemap %s failed (rc %d): %s" % (PROG, r.returncode, r.stdout.decode("utf-8", "replace")[-800:]))
    return out


def leb(b, i):
    r = s = 0
    while True:
        x = b[i]
        i += 1
        r |= (x & 0x7F) << s
        s += 7
        if x < 0x80:
            return r, i


def source_map(path):
    """the module's map: its `sourceMappingURL` section's data URL, decoded"""
    b = open(path, "rb").read()
    i = 8
    while i < len(b):
        sid = b[i]
        n, j = leb(b, i + 1)
        if sid == 0:
            l, k = leb(b, j)
            if b[k:k + l] == b"sourceMappingURL":
                u, q = leb(b, k + l)
                url = b[q:q + u].decode()
                return json.loads(base64.b64decode(url.split(",", 1)[1]))
        i = j + n
    return None


def segments(m):
    """[(offset, source, line, col)] in offset order (one generated line; source -1 where a segment names none)"""
    out, g, s, l, c = [], 0, 0, 0, 0
    for seg in m["mappings"].split(","):
        vals, v, sh = [], 0, 0
        for ch in seg:
            d = B64.index(ch)
            v |= (d & 31) << sh
            sh += 5
            if not d & 32:
                vals.append(-(v >> 1) if v & 1 else v >> 1)
                v, sh = 0, 0
        if not vals:
            continue
        g += vals[0]
        if len(vals) >= 4:
            s, l, c = s + vals[1], l + vals[2], c + vals[3]
            out.append((g, s, l, c))
        else:
            out.append((g, -1, 0, 0))
    return out


def at(segs, offs, off):
    """the segment covering module offset `off` (the last at or before it)"""
    k = bisect.bisect_right(offs, off) - 1
    return segs[k] if k >= 0 else None


def func_range(m, name):
    """[code start, next function's code start) of the function x_vs_funcs names `name`"""
    fs = sorted(m["x_vs_funcs"], key=lambda f: f[1])
    for k, f in enumerate(fs):
        if f[2] == name:
            return f[1], (fs[k + 1][1] if k + 1 < len(fs) else 1 << 60)
    return None


def line_of(text, needle):
    """the 0-based line of the first line of `text` holding `needle`"""
    for k, ln in enumerate(text.split("\n")):
        if needle in ln:
            return k
    return None


class Cdp:
    """the page's CDP session, its events kept in order"""

    def __init__(self, page):
        self.s = page.context.new_cdp_session(page)
        self.page = page
        self.ev = []
        for name in ("Debugger.scriptParsed", "Debugger.paused", "Debugger.resumed"):
            self.s.on(name, lambda p, name=name: self.ev.append((name, p)))

    def send(self, m, p=None):
        return self.s.send(m, p or {})

    def wait(self, pred, secs):
        t0 = time.time()
        while time.time() - t0 < secs:
            for k, e in enumerate(self.ev):
                if pred(e):
                    del self.ev[k]
                    return e[1]
            self.page.wait_for_timeout(50)
        return None


def main():
    from playwright.sync_api import sync_playwright
    wasm = compile_page()
    serve = hostlib.compile_vs(SERVE)
    m = source_map(wasm)
    C.check("the page build carries its source map", m is not None and m.get("version") == 3, (wasm,))
    if m is None:
        C.done()
    srcs, conts = m["sources"], m.get("sourcesContent") or []
    missing = [s for k, s in enumerate(srcs) if k >= len(conts) or conts[k] is None]
    C.check("every source the map names has its text (sourcesContent)", srcs and not missing, (len(srcs), missing[:8]))
    segs = segments(m)
    offs = [s[0] for s in segs]
    sidx = {s: k for k, s in enumerate(srcs)}
    hyd = next((k for k, s in enumerate(srcs) if s.startswith("wasm-dsl/")), None)
    C.check("the map names the hydrated wasm DSL among its sources", hyd is not None, (srcs[:6],))

    def first_seg(fn, src_suffix, line=None):
        r = func_range(m, fn)
        if r is None:
            return None
        for g, s, l, c in segs:
            if r[0] <= g < r[1] and s >= 0 and srcs[s].endswith(src_suffix) and (line is None or l == line):
                return (g, s, l, c)
        return None

    prog_src = next((s for s in srcs if s.endswith("devtools_sm.vs")), None)
    tick_line = line_of(conts[sidx[prog_src]], "(let [v (mapv inc (range n))") if prog_src else None
    targets = {
        "the program's `tick`": first_seg("devtools-sm/tick", "devtools_sm.vs", tick_line),
        # clojure.core/mapv is vs.core's prog--mapv (core.vs `(defn prog--mapv …)`); the link names it so. MEASURED
        # before (2026-12-05): "vs.core/mapv" names no function of the module, and this target read None
        "vs.core's `mapv` (core.vs)": first_seg("vs.core/prog--mapv", "src/vs/core.vs"),
        "eve's `crc32-portable` (crc32.cljc)": first_seg("eve.crc32/crc32-portable", "eve/crc32.cljc"),
    }
    for what, t in targets.items():
        C.check("the map has a mapping into %s" % what, t is not None, (what,))

    tmp = tempfile.mkdtemp(prefix="vs-devtools-sm-")
    port = hostlib.free_port()
    srv = hostlib.Proc([AOT, "--host", "--inherit-env", "--dir", "/::/", serve, ROOT, wasm, str(port)])
    try:
        first = srv.wait_line(60, 0)
        C.check("the page host's server (serve.vs) is listening", first is not None and "browser host" in first,
                (first, srv.stderr_text()[-400:]))
        with sync_playwright() as pw:
            br = pw.chromium.launch(executable_path=chromium(), args=["--no-sandbox"])
            page = br.new_page()
            logs = []
            page.on("console", lambda msg: logs.append(msg.text))
            page.goto("http://127.0.0.1:%d/dom.html" % port)
            t0 = time.time()
            while time.time() - t0 < 120 and not any(l.startswith("tick:") for l in logs):
                page.wait_for_timeout(100)
            C.check("the program runs on the page's thread and ticks", any(l.startswith("tick:") for l in logs), (logs[-4:],))
            cdp = Cdp(page)
            cdp.send("Debugger.enable")
            sp = cdp.wait(lambda e: e[0] == "Debugger.scriptParsed" and e[1].get("scriptLanguage") == "WebAssembly"
                          and e[1].get("sourceMapURL", "").startswith("data:"), 30)
            C.check("DevTools sees the module with its source map", sp is not None, ())
            if sp is None:
                br.close()
                return
            sid = sp["scriptId"]

            def hit(what, t):
                """a breakpoint at t's offset is hit; the paused offset maps back to t's line"""
                bp = cdp.send("Debugger.setBreakpoint", {"location": {"scriptId": sid, "lineNumber": 0, "columnNumber": t[0]}})
                p = cdp.wait(lambda e: e[0] == "Debugger.paused", 20)
                cdp.send("Debugger.removeBreakpoint", {"breakpointId": bp["breakpointId"]})
                ok = p is not None
                got = None
                if ok:
                    off = p["callFrames"][0]["location"]["columnNumber"]
                    got = at(segs, offs, off)
                C.check("a breakpoint in %s is hit at the map's offset and maps back to %s:%d" % (what, srcs[t[1]], t[2] + 1),
                        ok and got is not None and got[1] == t[1] and got[2] == t[2],
                        (t, p and p["callFrames"][0]["location"], got))
                return p

            p = hit("the program's `tick`", targets["the program's `tick`"]) if targets["the program's `tick`"] else None
            if p:
                names = [f.get("functionName", "") for f in p["callFrames"]]
                C.check("the paused call stack names its functions (the name section)",
                        any("tick" in n for n in names) and all(n for n in names[:3]), (names[:6],))
                cdp.send("Debugger.resume")
            if targets["eve's `crc32-portable` (crc32.cljc)"]:
                if hit("eve's `crc32-portable`", targets["eve's `crc32-portable` (crc32.cljc)"]):
                    cdp.send("Debugger.resume")
            p = hit("vs.core's `mapv`", targets["vs.core's `mapv` (core.vs)"]) if targets["vs.core's `mapv` (core.vs)"] else None
            if p:
                cdp.send("Debugger.resume")
            # a function no source covers: a breakpoint on a hydrated body line of each of the first functions the
            # hydrated text holds (one a function: its second segment, a body form's); whichever runs first pauses
            hsegs, seen, prev = [], set(), None
            for g, s, l, c in segs:
                if s == hyd and c == 4 and prev is not None and prev[1] == hyd and prev[3] == 2 and l not in seen:
                    hsegs.append((g, s, l, c))
                    seen.add(l)
                prev = (g, s, l, c)
            C.check("the hydrated text maps body forms to instructions", len(hsegs) > 0, (len(hsegs),))
            text = conts[hyd] if hyd is not None else ""
            lines = text.split("\n")
            bps, by_off = [], {}
            # a breakpoint is where V8 resolves it (`actualLocation`): the next breakable instruction when the line's
            # first is not one — MEASURED (2026-12-05): a hydrated line whose code opens with `block` (02 7f) at 59717
            # paused at 59719, the global.get after it, which the map reads back to the same line
            for h in hsegs[:400]:
                r = cdp.send("Debugger.setBreakpoint", {"location": {"scriptId": sid, "lineNumber": 0, "columnNumber": h[0]}})
                bps.append(r["breakpointId"])
                by_off[(r.get("actualLocation") or {}).get("columnNumber", h[0])] = h
            q = cdp.wait(lambda e: e[0] == "Debugger.paused", 30) if bps else None
            for b in bps:
                cdp.send("Debugger.removeBreakpoint", {"breakpointId": b})
            off = q and q["callFrames"][0]["location"]["columnNumber"]
            h = by_off.get(off) if q else None
            got = at(segs, offs, off) if q else None
            C.check("a breakpoint on a hydrated line (a function with no source text) is hit at its offset and maps back to it",
                    h is not None and got is not None and got[1] == hyd and got[2] == h[2],
                    (len(bps), q and q["callFrames"][0]["location"], got))
            if h is not None:
                ln = lines[h[2]] if h[2] < len(lines) else ""
                C.check("the hydrated line is wasm DSL", ln.strip().startswith("("), (ln[:120],))
                names = [f.get("functionName", "") for f in q["callFrames"]]
                C.check("the paused call stack in a hydrated function names its functions", all(n for n in names[:3]), (names[:6],))
            if q:
                cdp.send("Debugger.resume")
            br.close()
    finally:
        srv.stop()
        shutil.rmtree(tmp, ignore_errors=True)
    C.done()


main()
