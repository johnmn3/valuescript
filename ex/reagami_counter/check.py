#!/usr/bin/env python3
"""vs/ex/reagami_counter/check.py — the reagami counter demo in Chromium, end to end: the program (core.cljs compiled
by VS) renders the counter into #app from its Web Worker; ten clicks count to 1000, d3 grows the bar to 100% and
canvas-confetti fires at the tenth. Python Playwright over the browser page host (vs/term/hosts/browser/serve.py
--page index.html) — no JavaScript test driver.

    python3 vs/ex/reagami_counter/check.py [program.wasm]     (compiles core.cljs when no program is given)

One line per check, then `REAGAMI-COUNTER: <passed>/<checks> -> PASS|FAIL`; exit 0 only when every check holds."""
import os, re, subprocess, sys, tempfile, time
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
VS_ROOT = os.path.dirname(os.path.dirname(HERE))
SERVE = os.path.join(VS_ROOT, "term", "hosts", "browser", "serve.py")
checks = []


def check(name, ok, detail=""):
    checks.append(bool(ok))
    print("  %s  %s%s" % ("PASS" if ok else "FAIL", name, ("  (%s)" % detail) if detail and not ok else ""), flush=True)


def compile_demo():
    out = os.path.join(tempfile.mkdtemp(prefix="reagami-counter-"), "program.wasm")
    vs = subprocess.run(["bash", "-lc", "command -v vs"], capture_output=True, text=True).stdout.strip() or \
        os.path.join(VS_ROOT, "bin", "vs")
    t0 = time.time()
    r = subprocess.run([vs, "compile", os.path.join(HERE, "core.cljs"), "-o", out], cwd=VS_ROOT,
                       capture_output=True, text=True, timeout=900)
    check("core.cljs compiles (%.0f s)" % (time.time() - t0), r.returncode == 0 and os.path.exists(out),
          (r.stderr or r.stdout)[-400:])
    return out if r.returncode == 0 else None


def main():
    wasm = sys.argv[1] if len(sys.argv) > 1 else compile_demo()
    if not wasm:
        return finish()
    srv = subprocess.Popen([sys.executable, SERVE, wasm, "0", "--page", os.path.join(HERE, "index.html")],
                           stdout=subprocess.PIPE, text=True)
    try:
        line = srv.stdout.readline()
        m = re.search(r"(http://127\.0\.0\.1:\d+/)", line)
        check("the page host serves", m is not None, line.strip())
        if not m:
            return finish()
        url = m.group(1)
        errors, failed, console = [], [], []
        with sync_playwright() as p:
            # $CHROMIUM, else the session image's pre-installed Chromium (its Playwright package can be a build ahead of
            # the browsers beside it), else Playwright's own
            exe = os.environ.get("CHROMIUM") or ("/opt/pw-browsers/chromium" if os.path.exists("/opt/pw-browsers/chromium") else None)
            browser = p.chromium.launch(**({"executable_path": exe, "args": ["--no-sandbox"]} if exe else {}))
            page = browser.new_page()
            page.on("pageerror", lambda e: errors.append(str(e)))
            page.on("console", lambda m: console.append("%s: %s" % (m.type, m.text)))
            page.on("requestfailed", lambda r: failed.append("%s %s" % (r.url, r.failure)))
            page.on("response", lambda r: failed.append("%d %s" % (r.status, r.url)) if r.status >= 400 else None)
            t0 = time.time()
            page.goto(url, wait_until="load")
            page.wait_for_selector("#app button", timeout=120000)
            check("first paint: the counter rendered %.0f ms after navigation" % ((time.time() - t0) * 1000), True)
            app = page.locator("#app")
            check("Counted: 0 before a click", "Counted: 0" in app.inner_text(), app.inner_text())
            check("#app holds the svg bar", page.locator("#app svg rect#bar").count() == 1)
            check("the page's placeholder is gone (the first render emptied #app)", "Loading" not in app.inner_text(),
                  app.inner_text()[:80])
            button = page.locator("#app button")
            for i in range(1, 11):
                button.click()
                page.wait_for_function("n => document.querySelector('#app').innerText.includes('Counted: ' + n)",
                                       arg=str(i * 100), timeout=30000)
            check("ten clicks: Counted: 1000", "Counted: 1000" in app.inner_text(), app.inner_text())
            page.wait_for_timeout(600)   # d3's 300 ms transition
            width = page.eval_on_selector("#bar", "e => e.getAttribute('width')")
            check("d3 grew the bar to 100%", width == "100%", width)
            check("canvas-confetti fired at ten (its canvas is on the page)",
                  page.evaluate("document.querySelectorAll('canvas').length") >= 1)
            check("the program runs in a Web Worker (no JSPI on this page)",
                  page.evaluate("typeof window.vsJspiStart === 'undefined'"))
            check("no page errors", not errors, "; ".join(errors[:3]))
            check("no failed requests", not failed, "; ".join(failed[:3]))
            if not all(checks):
                print("  console (last 15):")
                for c in console[-15:]:
                    print("    " + c[:300])
            browser.close()
    finally:
        srv.terminate()
    finish()


def finish():
    n, ok = len(checks), sum(checks)
    print("REAGAMI-COUNTER: %d/%d -> %s" % (ok, n, "PASS" if n and ok == n else "FAIL"), flush=True)
    sys.exit(0 if n and ok == n else 1)


if __name__ == "__main__":
    main()
