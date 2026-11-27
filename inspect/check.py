#!/usr/bin/env python3
"""vs/inspect/check.py — `vs inspect` end to end (INSPECT-SIMULATOR-PLAN U7): the verb starts the simulator — the blob
broker, the atom broker (atom.broker's program under inspect/cf_sim.vs), three thread runtimes — and serves the
dashboard; the page (Chromium) maps every node green — browser, server, broker, blob broker, three thread runtimes, two atoms —
a swap! from the page moves the counter's epoch and value and the store counts the PUTs, the broker answers /health, a
pool job runs on a thread runtime and the map lights it, the console runs `vs -e` on the server, and Ctrl+C stops every
node (each node's port closed). Python Playwright — no JavaScript test driver.

    python3 vs/inspect/check.py

One line per check, then `VS-INSPECT: <passed>/<checks> -> PASS|FAIL`; exit 0 only when every check holds."""
import json
import os
import re
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.request
from playwright.sync_api import sync_playwright

HERE = os.path.dirname(os.path.abspath(__file__))
VSROOT = os.path.dirname(HERE)
checks = []
GREEN = "#3fb950"


def check(name, ok, detail=""):
    checks.append(bool(ok))
    print("  %s  %s%s" % ("PASS" if ok else "FAIL", name, ("  (%s)" % str(detail)[:300]) if detail and not ok else ""),
          flush=True)


def finish():
    n, ok = len(checks), sum(checks)
    print("VS-INSPECT: %d/%d -> %s" % (ok, n, "PASS" if n and ok == n else "FAIL"), flush=True)
    sys.exit(0 if n and ok == n else 1)


def main():
    # this tree's vs, never the first on PATH (a worktree checks itself): VS_BIN, else the native `vs` when it is built
    # (spike/chicory-selfhost/aot/out/vs), else bin/vs (the bash leg: its dashboard compile runs on wasmtime, minutes)
    native = os.path.join(VSROOT, "spike", "chicory-selfhost", "aot", "out", "vs")
    vs = os.environ.get("VS_BIN") or (native if os.access(native, os.X_OK) else os.path.join(VSROOT, "bin", "vs"))
    proc = subprocess.Popen([vs, "inspect", "--no-open"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                            start_new_session=True)
    out, url = [], None
    t0 = time.time()

    def pump():
        for line in proc.stdout:
            out.append(line.rstrip("\n"))
    threading.Thread(target=pump, daemon=True).start()
    while time.time() - t0 < 900 and url is None and proc.poll() is None:
        for line in out:
            m = re.search(r"vs inspect: (http://127\.0\.0\.1:\d+/)", line)
            if m:
                url = m.group(1)
        time.sleep(0.5)
    check("`vs inspect --no-open` starts the network and serves the dashboard (%.0f s)" % (time.time() - t0),
          url is not None, "\n".join(out[-12:]))
    if not url:
        proc.kill()
        return finish()
    errors, console = [], []
    pids, ports = [], []
    try:
        req = urllib.request.Request(url + "api/topology")
        nodes = json.loads(urllib.request.urlopen(req, timeout=10).read())["nodes"]
        pids = [n["pid"] for n in nodes if n.get("pid")]
        ports = [int(m.group(1)) for m in (re.search(r":(\d+)", n.get("url") or "") for n in nodes) if m]
    except Exception as e:
        out.append("topology: %s" % e)
    try:
        with sync_playwright() as p:
            exe = os.environ.get("CHROMIUM") or ("/opt/pw-browsers/chromium" if os.path.exists("/opt/pw-browsers/chromium") else None)
            browser = p.chromium.launch(**({"executable_path": exe, "args": ["--no-sandbox"]} if exe else {}))
            page = browser.new_page(viewport={"width": 1400, "height": 900})
            page.on("pageerror", lambda e: errors.append(str(e)))
            page.on("console", lambda m: console.append("%s: %s" % (m.type, m.text)))
            t1 = time.time()
            page.goto(url, wait_until="load")
            page.wait_for_function("() => window.__INSPECT_READY__ === true", timeout=180000)
            check("the dashboard booted: its atoms made and read (%.1f s)" % (time.time() - t1), True)
            check("the page's placeholder is gone", "Starting the inspector" not in page.inner_text("body"))
            check("the map holds nine nodes (browser, server, broker, blob broker, three thread runtimes, two atoms)",
                  page.locator("#map g.node").count() == 9
                  and page.locator("#map g.node", has_text="Coordinator").count() == 0,
                  page.locator("#map g.node").count())
            all_green = False
            for _ in range(30):
                fills = page.eval_on_selector_all("#map g.node circle", "cs => cs.map(c => c.getAttribute('fill'))")
                if fills and all(f == GREEN for f in fills):
                    all_green = True
                    break
                page.wait_for_timeout(500)
            check("every node is up (green)", all_green, fills)

            def node(label):
                page.locator("#map g.node", has_text=label).first.click()
                page.wait_for_timeout(400)

            node("atom broker")
            page.wait_for_timeout(2500)
            aside = page.locator("aside")
            check("the broker answers /health 200", "200" in aside.inner_text(), aside.inner_text()[:200])
            node("atom counter")
            page.wait_for_timeout(2500)
            text = aside.inner_text()
            m = re.search(r"epoch\s+(\d+)", text)
            e0 = int(m.group(1)) if m else -1
            n0 = re.search(r":n (\d+)", text)
            n0 = int(n0.group(1)) if n0 else -1
            check("the counter's value is on the page", n0 >= 0, text[:200])
            page.locator("aside button", has_text="swap!").first.click()
            moved = False
            for _ in range(40):
                page.wait_for_timeout(500)
                text = aside.inner_text()
                m = re.search(r"epoch\s+(\d+)", text)
                n1 = re.search(r":n (\d+)", text)
                if m and n1 and int(m.group(1)) > e0 and int(n1.group(1)) == n0 + 1:
                    moved = True
                    break
            check("swap! from the page: the epoch moved and :n is one more", moved, text[:200])
            node("blob broker")
            page.wait_for_timeout(2500)
            text = aside.inner_text()
            m = re.search(r"PUTs\s+(\d+)", text)
            check("the store counts the presigned PUTs", m is not None and int(m.group(1)) > 0, text[:200])
            node("thread runtime 0")
            page.locator("aside button", has_text="run who").first.click()
            ran = None
            for _ in range(240):
                page.wait_for_timeout(500)
                m = re.search(r"ran on (t\d+)", aside.inner_text())
                if m:
                    ran = m.group(1)
                    break
            lit = page.eval_on_selector_all("#map g.node rect[stroke='#d29922']", "rs => rs.length")
            check("a pool job ran on a thread runtime (%s) and the map lights it" % ran, ran is not None and lit == 1,
                  aside.inner_text()[-200:])
            page.locator("aside textarea").fill("(map inc [1 2 3])")
            page.get_by_role("button", name="run", exact=True).click()   # exactly "run": has_text also matches "run who on the pool"
            ok = False
            for _ in range(120):
                page.wait_for_timeout(500)
                if "(2 3 4)" in aside.inner_text():
                    ok = True
                    break
            check("the console ran `vs -e` on the server: (2 3 4)", ok, aside.inner_text()[-200:])
            check("no page errors", not errors, "; ".join(errors[:3]))
            if not all(checks):
                print("  console (last 15):")
                for c in console[-15:]:
                    print("    " + c[:300])
            browser.close()
    finally:
        os.killpg(proc.pid, signal.SIGINT)
        # every node stopped = the launcher's process group empty, every pid the topology named gone, and every node's
        # port closed (the simulator's nodes run in process groups of their own, which the host's SIGINT reaches)
        def alive(pid):
            try:
                with open("/proc/%d/stat" % pid) as f:
                    return f.read().split()[2] != "Z"
            except OSError:
                return False
        stopped, t2 = False, time.time()
        while time.time() - t2 < 45:
            proc.poll()                          # reaps the launcher once it exits: a zombie still counts in its group
            try:
                os.killpg(proc.pid, 0)
            except ProcessLookupError:
                if not [q for q in pids if alive(q)]:
                    stopped = True
                    break
            time.sleep(0.25)
        left = "" if stopped else subprocess.run(["ps", "-o", "pid,cmd", "-g", str(proc.pid)], capture_output=True,
                                                 text=True).stdout + " nodes:%s" % [q for q in pids if alive(q)]
        if not stopped:
            os.killpg(proc.pid, signal.SIGKILL)
        port = int(re.search(r":(\d+)/", url).group(1))
        def shut(q):
            with socket.socket() as s:
                return s.connect_ex(("127.0.0.1", q)) != 0
        closed = all(shut(q) for q in [port] + ports)
        check("Ctrl+C stops every node (no process of the run left after %.1f s, the port closed)" % (time.time() - t2),
              stopped and closed, "closed=%s left=%s" % (closed, left.strip()[:200]))
    finish()


if __name__ == "__main__":
    main()
