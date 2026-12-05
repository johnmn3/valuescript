#!/usr/bin/env python3
"""The browser mesh (src/term/hosts/browser: mesh-page.js starts the page host dom.js with the `mesh` family, mesh.js; dom.js
runs mesh.vs, which builds the mesh and serves the threads the page; mesh-worker.js is each thread) in headless Chromium:
VS programs' futures, pmap and cljs-thread spawn on Web Workers over ONE shared memory, with the page's DOM.

    python3 test/hosts/browser/threads_test.py [--p3 DIR]

Each program is compiled with the mesh link (VS_LINK_MESH=1: <stem>.threads.wasm and its .tcb.json beside the module;
toolchain/wasm-threads/transform.py when the link writes none), served by serve.vs --mesh on the native launcher's host
(vs-aot --host), and opened at /mesh.html?workers=N (a program with its own page: / with --page). Checks:
  core   — progs/threads_core.vs: a future's thread id is a worker's, not main's; @(future (+ 1 2)) is 3; a cljs-thread
           @(spawn (yield 42)) is 42; the pool the program sees is the count the mesh program chose from the page's
           workers= (one instance per worker and one for main: the count is VS's), at 1 and at 3 workers;
  bridge — mesh.js, mesh-worker.js and mesh-page.js name no thread count and no role (no export the protocol enters, no `workers`);
  serve  — HEAD of the mesh routes answers GET's head without a body; the 44 MB threads module served three times by one
           server, whole each time (the second load once ran serve.vs out of slab);
  fail   — a worker loop that traps, and one that answers status 1 (progs/mesh_worker_{trap,status1}.wat), end the run
           with their `vs-mesh: crash:` line and code (134, 1); a page without cross-origin isolation fails by name;
  dom    — the reagami counter (docs/examples/reagami_counter) threaded on its own page: ten clicks count to 1000, d3's
           bar, canvas-confetti; progs/dom_future.cljs: a future's worker id differs from main's while a click updates
           the page;
  P2     — atom.broker c211094827f/a9c42fe33a5's twelve checks: progs/mesh_proof.vs on 3 workers against the Node mesh
           host's run of the same module (toolchain/wasm-threads/mesh.mjs), and toolchain/wasm-threads/bench-canon.vs's
           checksum on 4 workers against Node's;
  --p3 DIR — each <prog>.vs / .cljs in DIR (the P3 cljs-thread battery: `git archive ebbdac9e7 test-cljs-thread`) on 3
           workers, its output against <prog>.expected-mesh, else <prog>.expected.
Environment: VS_BIN (the vs to compile with; default this tree's bin/vs), VS_AOT (default this tree's
src/engine/aot/out/vs-aot), CHROMIUM (default the Playwright build under /opt/pw-browsers); HTTPS_PROXY, when set, is
the page's proxy for the reagami page's CDN scripts (d3, canvas-confetti)."""
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request
import http.server

sys.path.insert(0, os.path.join(os.path.dirname(os.path.realpath(__file__)), ".."))
import hostlib

C = hostlib.Checks("browser-mesh")
HERE = os.path.dirname(os.path.realpath(__file__))
ROOT = os.path.join(hostlib.VSROOT, "src", "term", "hosts", "browser")
VS = os.environ.get("VS_BIN") or os.path.join(hostlib.VSROOT, "bin", "vs")
AOT = os.environ.get("VS_AOT") or os.path.join(hostlib.VSROOT, "src", "engine", "aot", "out", "vs-aot")
WABT = os.path.join(os.path.expanduser("~"), ".cache", "vs-tools", "wabt-1.0.39", "bin")


def chromium():
    c = os.environ.get("CHROMIUM") or next(iter(sorted(glob.glob("/opt/pw-browsers/chromium-*/chrome-linux*/chrome"))), None)
    if not c or not os.path.exists(c):
        raise RuntimeError("no Chromium: set CHROMIUM")
    return c


def validate(m):
    """wabt's wasm-validate over `m` (threads and exceptions on): the compiles below run with VS_COMPILE_VALIDATE=0, which
    skips the native front's own validation — a native build of the whole module by the native engine (clang, minutes a
    program on this box; it exited 73 under load, MEASURED 2026-12-05, on a module wasm-validate accepts)"""
    v = os.path.join(WABT, "wasm-validate")
    if not os.path.exists(v):
        return
    r = subprocess.run([v, "--enable-threads", "--enable-exceptions", m], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    if r.returncode != 0:
        raise RuntimeError("%s does not validate: %s" % (m, r.stdout.decode("utf-8", "replace")[-400:]))


def vs_compile(src, out, mesh):
    env = dict(os.environ, VS_COMPILE_VALIDATE="0")
    if mesh:
        env["VS_LINK_MESH"] = "1"
    r = subprocess.run([VS, "compile", src, "-o", out], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if r.returncode != 0 or not os.path.exists(out):
        raise RuntimeError("vs compile %s failed (rc %d): %s" % (src, r.returncode, (r.stdout + r.stderr).decode("utf-8", "replace")[-600:]))


def compile_threads(src):
    """a program -> its threads module (cached by hostlib's build hash): the mesh link's, else transform.py's"""
    base = os.path.join(hostlib._cache_dir(), "mesh-%s-%s" % (os.path.splitext(os.path.basename(src))[0], hostlib._build_hash([src])[:16]))
    plain, threads = base + ".wasm", base + ".threads.wasm"
    if os.path.exists(threads) and os.path.exists(threads + ".tcb.json"):
        return threads
    vs_compile(src, plain, True)
    if not (os.path.exists(threads) and os.path.exists(threads + ".tcb.json")):
        t = subprocess.run(["python3", os.path.join(hostlib.VSROOT, "toolchain", "wasm-threads", "transform.py"), plain, base + ".names", threads],
                           env=dict(os.environ, PATH=WABT + os.pathsep + os.environ.get("PATH", "")),
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if t.returncode != 0:
            raise RuntimeError("transform.py %s failed: %s" % (src, t.stdout.decode("utf-8", "replace")[-600:]))
    validate(threads)
    return threads


def compile_plain(src):
    out = os.path.join(hostlib._cache_dir(), "%s-%s.wasm" % (os.path.splitext(os.path.basename(src))[0], hostlib._build_hash([src])[:16]))
    if not os.path.exists(out):
        vs_compile(src, out, False)
        validate(out)
    return out


def node_mesh(threads, workers, args=()):
    r = subprocess.run(["node", "--experimental-wasm-exnref", os.path.join(hostlib.VSROOT, "toolchain", "wasm-threads", "mesh.mjs"),
                        threads, "--workers", str(workers)] + (["--"] + list(args) if args else []),
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=300)
    return r.returncode, r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")


class Site:
    """serve.vs --mesh over one threads module (and --page PAGE: a program's own page at /), for one group of checks"""

    def __init__(self, serve_wasm, mesh_wasm, threads, page=None):
        self.port = hostlib.free_port()
        self.srv = hostlib.Proc([AOT, "--host", "--inherit-env", "--dir", "/::/", serve_wasm, ROOT, threads, str(self.port),
                                 "--mesh", mesh_wasm] + (["--page", page] if page else []))
        first = self.srv.wait_line(60, 0)
        if not (first and "browser host" in first):
            raise RuntimeError("serve.vs did not listen: %r %s" % (first, self.srv.stderr_text()[-400:]))

    def url(self, path):
        return "http://127.0.0.1:%d%s" % (self.port, path)

    def stop(self):
        self.srv.stop()


def fetch(url, method="GET", timeout=120):
    """(status, headers, body length, body) of one request"""
    req = urllib.request.Request(url, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            body = r.read()
            return r.status, dict(r.headers), len(body), body
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), 0, b""


def new_page(browser):
    proxy = os.environ.get("HTTPS_PROXY") or os.environ.get("https_proxy")
    ctx = browser.new_context(ignore_https_errors=True,
                              **({"proxy": {"server": proxy, "bypass": "127.0.0.1,localhost"}} if proxy else {}))
    page = ctx.new_page()
    page.errs = []
    page.on("pageerror", lambda e: page.errs.append(str(e)))
    return page


def run_page(browser, site, query, timeout_ms, base=None):
    page = new_page(browser)
    page.goto((base or site.url("/mesh.html")) + "?" + query)
    isolated = page.evaluate("crossOriginIsolated")
    try:
        page.wait_for_function("window.__meshState !== 'running'", timeout=timeout_ms, polling=100)
    except Exception:
        pass
    r = {"isolated": isolated, "state": page.evaluate("window.__meshState"), "result": page.evaluate("window.__meshResult"),
         "out": page.evaluate("window.__meshOut()"), "log": page.evaluate("window.__meshLog ? window.__meshLog() : ''"),
         "threads": page.evaluate("window.__meshThreads ? window.__meshThreads() : -1"), "errs": page.errs}
    page.context.close()
    return r


def compile_wat(name):
    """a progs/<name>.wat stand-in module -> ~/.cache/vs-hosts, with the sidecar the mesh program reads"""
    src = os.path.join(HERE, "progs", name + ".wat")
    out = os.path.join(hostlib._cache_dir(), "%s-%s.wasm" % (name, hostlib._build_hash([src])[:16]))
    if not os.path.exists(out):
        r = subprocess.run([os.path.join(WABT, "wat2wasm"), "--enable-threads", src, "-o", out],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if r.returncode != 0:
            raise RuntimeError("wat2wasm %s: %s" % (src, r.stdout.decode("utf-8", "replace")))
    with open(out + ".tcb.json", "w") as f:
        f.write('{"tcb_base": 0, "tcb_size": 0, "mem_initial": 1, "mem_maximum": 16, "setters": [], "max_workers": 64}')
    return out


class PlainSite:
    """the browser host's directory over plain HTTP — no COOP/COEP: a page that is not cross-origin isolated"""

    def __init__(self):
        class Quiet(http.server.SimpleHTTPRequestHandler):
            def log_message(self, *a):
                pass
        handler = lambda *a, **k: Quiet(*a, directory=ROOT, **k)
        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def url(self, path):
        return "http://127.0.0.1:%d%s" % (self.port, path)

    def stop(self):
        self.httpd.shutdown()


def line_value(out, key):
    m = re.search(r"^%s (.*)$" % re.escape(key), out, re.M)
    return m.group(1).strip() if m else None


def code_lines(path):
    """the bridge's code lines, its // comments left out"""
    return [re.sub(r"//.*$", "", l) for l in open(path, encoding="utf-8").read().split("\n")]


def bridge_checks():
    bad = []
    for f in ("mesh.js", "mesh-worker.js", "mesh-page.js"):
        for i, l in enumerate(code_lines(os.path.join(ROOT, f)), 1):
            for w in ("_start", "vs_thread_init", "vs_worker_loop", "vs_mesh_set_worker_id", "vs_mesh_shutdown", "setters",
                      "workers", "_initialize"):
                if w in l:
                    bad.append("%s:%d names %s" % (f, i, w))
    C.check("bridge: mesh.js, mesh-worker.js and mesh-page.js name no thread count and no role", not bad, bad)


def serve_checks(serve_wasm, mesh_wasm, threads, page):
    """HEAD of serve.vs's mesh routes; the threads module served whole three times by one server"""
    site = Site(serve_wasm, mesh_wasm, threads, page)
    try:
        heads = {}
        for route, path, ctype in (("/program.wasm", mesh_wasm, "application/wasm"), ("/threads.wasm", threads, "application/wasm"),
                                   ("/threads.tcb.json", threads + ".tcb.json", "application/json"),
                                   ("/", None, "text/html; charset=utf-8")):
            h = fetch(site.url(route), "HEAD")
            heads[route] = h
            g = fetch(site.url(route)) if route != "/threads.wasm" else None   # /threads.wasm's GETs are the loads below
            size = os.path.getsize(path) if path else g[2]
            C.check("serve: HEAD %s answers GET's head without a body (%s, Content-Length %s)" % (route, h[0], h[1].get("Content-Length")),
                    h[0] == 200 and h[2] == 0 and h[1].get("Content-Length") == str(size) and h[1].get("Content-Type") == ctype
                    and h[1].get("Cross-Origin-Embedder-Policy") == "require-corp"
                    and (g is None or (g[0] == 200 and g[2] == size and g[1].get("Content-Length") == h[1].get("Content-Length")
                                       and g[1].get("Content-Type") == ctype)),
                    (h[0], h[2], h[1], g and (g[0], g[2], g[1].get("Content-Length")), size))
        want = open(threads, "rb").read()
        for i in range(1, 4):
            t0 = time.time()
            g = fetch(site.url("/threads.wasm"), timeout=400)
            C.check("serve: load %d of the %d-byte threads module is whole (%.1f s)" % (i, len(want), time.time() - t0),
                    g[0] == 200 and g[3] == want and g[1].get("Content-Length") == heads["/threads.wasm"][1].get("Content-Length"),
                    (g[0], g[2], site.srv.stderr_text()[-300:]))
        mesh_page = fetch(site.url("/"))[3].decode("utf-8", "replace")
        C.check("serve: --page with --mesh serves the page with mesh-page.js in place of dom.js",
                '<script src="mesh-page.js"></script>' in mesh_page and 'src="dom.js"' not in mesh_page, mesh_page[-300:])
    finally:
        site.stop()


def fail_checks(browser, serve_wasm, mesh_wasm):
    """a worker loop's trap and status 1 end the run, named; a page without isolation fails by name"""
    for name, code, line in (("mesh_worker_trap", 134, "vs-mesh: crash: worker 1 trapped: trap: unreachable"),
                             ("mesh_worker_status1", 1, "vs-mesh: crash: worker 1: the globals image main published does not "
                                                       "match this module (vs_worker_loop status 1)")):
        site = Site(serve_wasm, mesh_wasm, compile_wat(name))
        try:
            r = run_page(browser, site, "workers=1", 30000)
        finally:
            site.stop()
        sys.stdout.write("  -- %s: %s\n%s" % (name, r["result"], r["log"][-600:]))
        C.check("fail %s: the run ends with code %d" % (name, code), r["state"] == "done" and (r["result"] or {}).get("code") == code,
                (r["state"], r["result"]))
        C.check("fail %s: the page names it: %s" % (name, line), line in r["log"], r["log"][-400:])
    site = PlainSite()
    try:
        r = run_page(browser, site, "workers=1", 10000)
    finally:
        site.stop()
    C.check("fail non-isolated: the page is not cross-origin isolated", r["isolated"] is False, r["isolated"])
    C.check("fail non-isolated: the run fails, named", r["state"] == "error" and (r["result"] or {}).get("error") == "not cross-origin isolated"
            and "vs-mesh: crash: the page is not cross-origin isolated" in r["out"] and r["threads"] == -1, (r["state"], r["result"], r["out"]))


def dom_checks(browser, serve_wasm, mesh_wasm, reagami, reagami_page, dom_future):
    """the reagami counter threaded on its own page; dom_future's ids"""
    site = Site(serve_wasm, mesh_wasm, reagami, reagami_page)
    page = new_page(browser)
    try:
        t0 = time.time()
        page.goto(site.url("/?workers=3"))
        app = lambda: page.inner_text("#app")
        try:
            page.wait_for_selector("#app button", timeout=300000)
            painted = True
        except Exception:
            painted = False
        sys.stdout.write("  -- reagami on the mesh page: first paint %.1f s; log:\n%s" % (time.time() - t0, page.evaluate("window.__meshLog()")[-800:]))
        C.check("dom reagami: the counter rendered on the mesh page", painted, (page.errs, page.evaluate("window.__meshLog()")[-400:]))
        C.check("dom reagami: the mesh program spawned 4 instances (3 workers + main)", page.evaluate("window.__meshThreads()") == 4,
                page.evaluate("window.__meshThreads()"))
        C.check("dom reagami: Counted: 0 before a click", painted and "Counted: 0" in app(), painted and app())
        if painted:
            for i in range(1, 11):
                page.click("#app button")
                try:
                    page.wait_for_function("document.querySelector('#app').innerText.includes('Counted: %d')" % (i * 100), timeout=30000)
                except Exception:
                    break
        C.check("dom reagami: ten clicks: Counted: 1000", painted and "Counted: 1000" in app(), painted and app())
        page.wait_for_timeout(600)   # d3's 300 ms transition
        w = page.evaluate("document.querySelector('#bar') && document.querySelector('#bar').getAttribute('width')")
        C.check("dom reagami: d3 grew the bar to 100%", w == "100%", w)
        C.check("dom reagami: canvas-confetti fired at ten (its canvas is on the page)", page.evaluate("document.querySelectorAll('canvas').length") > 0, None)
        C.check("dom reagami: the mesh program still runs (no crash)", page.evaluate("window.__meshState") == "running",
                (page.evaluate("window.__meshResult"), page.evaluate("window.__meshLog()")[-300:]))
        C.check("dom reagami: no page errors", not page.errs, page.errs[:3])
    finally:
        page.context.close()
        site.stop()
    if dom_future is None:
        return
    site = Site(serve_wasm, mesh_wasm, dom_future)
    page = new_page(browser)
    try:
        page.goto(site.url("/mesh.html?workers=2"))
        ids = lambda: page.inner_text("#ids") if page.query_selector("#ids") else ""
        try:
            page.wait_for_selector("#app button", timeout=300000)
            before = ids()
            page.click("#app button")
            page.wait_for_function("document.querySelector('#count').innerText === 'Counted: 100'", timeout=30000)
            ok = True
        except Exception:
            before, ok = ids(), False
        after, out = ids(), page.evaluate("window.__meshOut()")
        sys.stdout.write("  -- dom_future: before %r after %r; out %r\n" % (before, after, out[-200:]))
        main_id = line_value(out, "main-worker-id")
        m = re.match(r"future-worker (\d+) render-worker (\d+)", after)
        C.check("dom future: a click updated the page (Counted: 100)", ok, (page.errs, page.evaluate("window.__meshLog()")[-400:]))
        C.check("dom future: main's worker id is 0", main_id == "0", main_id)
        C.check("dom future: the future ran on a worker, not main (its id differs from main's)",
                m is not None and main_id is not None and m.group(1) != main_id and 1 <= int(m.group(1)) <= 2, (after, main_id))
        C.check("dom future: no page errors", not page.errs, page.errs[:3])
    finally:
        page.context.close()
        site.stop()


def main():
    from playwright.sync_api import sync_playwright
    p3 = sys.argv[sys.argv.index("--p3") + 1] if "--p3" in sys.argv else None
    bridge_checks()
    serve_wasm = compile_plain(os.path.join(ROOT, "serve.vs"))
    mesh_wasm = compile_plain(os.path.join(ROOT, "mesh.vs"))
    core = compile_threads(os.path.join(HERE, "progs", "threads_core.vs"))
    proof = compile_threads(os.path.join(HERE, "progs", "mesh_proof.vs"))
    bench = compile_threads(os.path.join(hostlib.VSROOT, "toolchain", "wasm-threads", "bench-canon.vs"))
    reagami_page = os.path.join(hostlib.VSROOT, "docs", "examples", "reagami_counter", "index.html")
    reagami = compile_threads(os.path.join(hostlib.VSROOT, "docs", "examples", "reagami_counter", "core.cljs"))
    dom_future = compile_threads(os.path.join(HERE, "progs", "dom_future.cljs"))
    serve_checks(serve_wasm, mesh_wasm, core, reagami_page)
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=chromium(), args=["--no-sandbox"])
        try:
            fail_checks(browser, serve_wasm, mesh_wasm)
            dom_checks(browser, serve_wasm, mesh_wasm, reagami, reagami_page, dom_future)
            # ── the done bar ──────────────────────────────────────────────────────────────────────────────────────
            for n in (3, 1):
                site = Site(serve_wasm, mesh_wasm, core)   # one server a page: see Site
                try:
                    r = run_page(browser, site, "workers=%d" % n, 300000)
                finally:
                    site.stop()
                out = r["out"]
                sys.stdout.write("  -- core, workers=%d: %s threads, result %s\n%s" % (n, r["threads"], r["result"], out))
                C.check("core w%d: the page is cross-origin isolated" % n, r["isolated"] is True, r["isolated"])
                C.check("core w%d: the run exits 0" % n, r["state"] == "done" and (r["result"] or {}).get("code") == 0, (r["state"], r["result"], out[-300:]))
                mw, fw = line_value(out, "main-worker-id"), line_value(out, "future-worker-id")
                C.check("core w%d: main's thread id is 0" % n, mw == "0", mw)
                C.check("core w%d: @(future (worker-id)) is a worker's id, not main's" % n,
                        fw is not None and fw.isdigit() and 1 <= int(fw) <= n and fw != mw, (fw, mw))
                C.check("core w%d: @(future (+ 1 2)) is 3" % n, line_value(out, "future-sum") == "3", line_value(out, "future-sum"))
                C.check("core w%d: @(spawn (yield 42)) is 42" % n, line_value(out, "spawn-yield") == "42", line_value(out, "spawn-yield"))
                C.check("core w%d: the pool the program sees is the mesh program's count" % n, line_value(out, "pool-size") == str(n),
                        line_value(out, "pool-size"))
                C.check("core w%d: the mesh program spawned %d instances (workers + main)" % (n, n + 1), r["threads"] == n + 1, r["threads"])
                C.check("core w%d: no page errors" % n, not r["errs"], r["errs"])

            # ── P2's twelve: the proof program and bench-canon against the Node mesh ─────────────────────────────────
            rc, node_proof, err = node_mesh(proof, 3)
            sys.stdout.write("  -- node mesh reference, proof (rc %d):\n%s%s" % (rc, node_proof, err[-300:] if rc else ""))
            rc_b, node_bench, err_b = node_mesh(bench, 4, ["bench"])
            node_sum = (re.search(r"checksum:\s*(\d+)", node_bench) or [None, None])[1]
            sys.stdout.write("  -- node mesh reference, bench (rc %d): %s%s" % (rc_b, node_bench, err_b[-300:] if rc_b else ""))
            site = Site(serve_wasm, mesh_wasm, proof)
            try:
                r = run_page(browser, site, "workers=3", 300000)
            finally:
                site.stop()
            out = r["out"]
            sys.stdout.write("  -- browser mesh proof (wall %s ms):\n%s" % ((r["result"] or {}).get("wallMs"), out))

            def wid(k):
                m = re.search(r"proof-%s= \[:%s (\d+)" % (k, k), out)
                return int(m.group(1)) if m else -1
            ids = [wid("a"), wid("b"), wid("c")]
            num = lambda key: int((re.search(r"%s=\s*(\d+)" % key, out) or [None, "-1"])[1])
            c_ms, tot_ms = num("proof-c-elapsed-ms"), num("proof-total-elapsed-ms")
            C.check("P2 isolated", r["isolated"] is True, r["isolated"])
            C.check("P2 exit-0", r["state"] == "done" and (r["result"] or {}).get("code") == 0, (r["state"], r["result"]))
            C.check("P2 three-workers", all(i >= 1 for i in ids) and len(set(ids)) == 3, ids)
            # a worker's strings and keywords whole, in place (println prints a string without its quotes, as Clojure's
            # does: P2's driver looked for "alpha" quoted; the Node mesh prints the same lines, matches-node below)
            C.check("P2 literals-whole", all(re.search(p, out) for p in (r"proof-a= \[:a \d+ alpha :kw-a\]", r"proof-b= \[:b \d+ beta :kw-b\]",
                                                                           r"proof-c= \[:c \d+ gamma :kw-c \[")), out[-300:])
            C.check("P2 worker-built-vector", re.search(r"proof-c-vecsum=\s*4950", out) is not None, out[-300:])
            C.check("P2 blocked-yet-responsive", 0 <= c_ms < 2000, c_ms)
            C.check("P2 blocked-in-parallel", 2800 <= tot_ms < 5500, tot_ms)
            values = lambda s: "\n".join(l for l in s.split("\n") if l.startswith("proof-") and "elapsed" not in l)
            C.check("P2 matches-node", rc == 0 and values(out) == values(node_proof), (values(out), values(node_proof)))
            C.check("P2 no-page-errors", not r["errs"], r["errs"])
            site = Site(serve_wasm, mesh_wasm, bench)
            try:
                b = run_page(browser, site, "workers=4&args=bench", 400000)
            finally:
                site.stop()
            b_sum = (re.search(r"checksum:\s*(\d+)", b["out"]) or [None, None])[1]
            sys.stdout.write("  -- browser mesh bench: %s (page wall %s ms; node checksum %s)\n"
                             % (b["out"].strip(), (b["result"] or {}).get("wallMs"), node_sum))
            C.check("P2 bench-exit-0", b["state"] == "done" and (b["result"] or {}).get("code") == 0, (b["state"], b["result"], b["out"][-300:]))
            C.check("P2 bench-checksum-matches-node", b_sum is not None and b_sum == node_sum, (b_sum, node_sum))
            C.check("P2 bench-no-page-errors", not b["errs"], b["errs"])

            # ── the P3 cljs-thread battery, when its directory is given ───────────────────────────────────────────
            if p3:
                for src in sorted(glob.glob(os.path.join(p3, "p3*.vs")) + glob.glob(os.path.join(p3, "p3*.cljs"))):
                    stem = os.path.splitext(src)[0]
                    if os.path.basename(stem) == "p3-bad-conveyer":
                        continue
                    exp = next((e for e in (stem + ".expected-mesh", stem + ".expected", stem.replace("_", "-") + ".expected")
                                if os.path.exists(e)), None)
                    try:
                        t = compile_threads(src)
                    except RuntimeError as e:
                        C.check("P3 %s compiles" % os.path.basename(src), False, str(e)[-300:])
                        continue
                    site = Site(serve_wasm, mesh_wasm, t)
                    try:
                        r = run_page(browser, site, "workers=3", 300000)
                    finally:
                        site.stop()
                    want = open(exp).read() if exp else None
                    nrc, nout, _ = node_mesh(t, 3)
                    sys.stdout.write("  -- P3 %s: %s\n%s  -- the Node mesh's run of the same module (rc %d): %s\n"
                                     % (os.path.basename(src), r["result"], r["out"], nrc,
                                        "equals the expected file" if nout == want else "differs from the expected file:\n" + nout))
                    C.check("P3 %s on the browser mesh equals %s" % (os.path.basename(src), os.path.basename(exp or "-")),
                            want is not None and r["out"] == want, r["out"][-300:])
        finally:
            browser.close()
    C.done()


if __name__ == "__main__":
    main()
