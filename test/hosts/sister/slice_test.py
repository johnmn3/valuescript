#!/usr/bin/env python3
"""The sister slice (D1 unit 1): one VS program in the primary seat makes one JVM-only call — java.lang.Long/
toBinaryString 42 — answered by the TeaVM sister over the cohost.bodies mailbox in shared Eve memory, checked against
JVM Clojure 1.12.0's "101010".

  VS seat:     test/hosts/sister/probes/call1.vs, compiled by `vs compile`, run under vs-eve-host (src/hosts/eve-mmap): it
               joins/creates the domain <root>/mb/prog-0001 (vs.eve-disk), posts the request, awaits the reply.
  sister seat: src/hosts/teavm-sister/sister.py over the route2 body image (role "sister": boot turn, then one serve turn
               per pump entry), its eve.region windows MAP_SHARED mappings of the same domain files.

The process binding of TOPOLOGY.md (two processes, one domain): the one-thread binding — the sister co-hosted in the
VS seat's embedder, pumped from VS's await — is the next step and is not this driver's.

  SISTER_IMAGE=<route2 body classes.wasm> python3 test/hosts/sister/slice_test.py

MEASURED 2026-11-23 06:32 ET (CP17 pair 9556c54e at its landing's records; the sister image: atom.broker
lane-m/teavm-u-repl-j6-wip25 b4ff5be + d9f8944 / 2d8f751 / 91795e1, build-p3.sh narrow OUTLINE=1; wasmtime 45.0.1):
  VS-POSTED vs-1-514215535 · teavm SISTER-TURN served= 1 · VS-CALL "101010"
  HOST-TEST: sister checks=4 pass=4 fail=0 (32s)
"""
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))
VS = os.path.realpath(os.path.join(HERE, "..", "..", ".."))
HOST = os.path.join(VS, ".work", "eve-mmap", "vs-eve-host")
SISTER = os.path.join(VS, "src", "hosts", "teavm-sister", "sister.py")
PROG = os.path.join(VS, "test", "hosts", "sister", "probes", "call1.vs")
JVM = '"101010"'   # JVM Clojure 1.12.0: (prn (Long/toBinaryString 42)), measured 2026-11-22 ET

checks = []


def check(what, ok, detail=""):
    checks.append(ok)
    print(("PASS " if ok else "FAIL ") + what + ("" if ok else " :: " + str(detail)[-1500:]), flush=True)


def main():
    img = os.environ.get("SISTER_IMAGE")
    if not img or not os.path.exists(img):
        print("SISTER_IMAGE names no image")
        return 2
    if not os.path.exists(HOST):
        subprocess.run(["bash", os.path.join(VS, "src", "hosts", "eve-mmap", "build")], check=True)
    wasm = os.environ.get("CALL1_WASM") or os.path.join(tempfile.mkdtemp(prefix="sister-call1-"), "call1.wasm")
    if not os.path.exists(wasm):
        r = subprocess.run([os.path.join(VS, "bin", "vs"), "compile", PROG, "-o", wasm], capture_output=True)
        check("call1.vs compiles", r.returncode == 0 and os.path.exists(wasm), (r.stdout + r.stderr)[-1500:])
        if not os.path.exists(wasm):
            return 1
    root = tempfile.mkdtemp(prefix="sister-root-")
    os.makedirs(os.path.join(root, "mb"), exist_ok=True)
    t0 = time.time()
    vs = subprocess.Popen([HOST, "--env", "SISTER_ROOT=" + root, "--eve-root", root, wasm],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    # the VS seat creates the domain and posts first; the sister starts on its VS-POSTED line (one creator per domain)
    head = []
    for line in iter(vs.stdout.readline, b""):
        head.append(line)
        if line.startswith(b"VS-POSTED"):
            break
    body = '{:dir "mb" :body :teavm :peer :vs :role "sister" :tag 42 :expect 1}'
    # --held-offers: the route2 body's Eve hosting layer starts a poll fiber that spins when run (jobs/p3-sister
    # VERDICT (b): eve.thread's domain watcher polls a region word with no park); the slice holds its events, as the
    # sister did for every image before it ran them (sched.py), until Eve's poll path parks
    sis = subprocess.Popen([sys.executable, "-I", SISTER, img, "--held-offers", "--file-root", root, "--body", body,
                            "--turns", os.environ.get("SISTER_TURNS", "2400"), "--pause-ms", "50"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        vo, _ = vs.communicate(timeout=int(os.environ.get("SLICE_TIMEOUT", "1500")))
    except subprocess.TimeoutExpired:
        vs.kill()
        vo, _ = vs.communicate()
    try:
        so, _ = sis.communicate(timeout=120)
    except subprocess.TimeoutExpired:
        sis.kill()
        so, _ = sis.communicate()
    vo = (b"".join(head) + vo).decode("utf-8", "replace")
    so = so.decode("utf-8", "replace")
    print("--- VS seat (rc %s)\n%s\n--- sister seat (rc %s)\n%s" % (vs.returncode, vo[-3000:], sis.returncode, so[-6000:]))
    call = [l for l in vo.splitlines() if l.startswith("VS-CALL ")]
    check("the VS seat posted to the sister's inbox", "VS-POSTED " in vo, vo)
    check("the sister booted (SISTER-READY)", "SISTER-READY" in so, so)
    check("the sister served the request (SISTER-DONE)", "SISTER-DONE" in so, so)
    check("VS's answer equals JVM Clojure 1.12.0's %s" % JVM, bool(call) and call[0][8:] == JVM, call or vo)
    n = len(checks)
    p = sum(1 for c in checks if c)
    print("HOST-TEST: sister checks=%d pass=%d fail=%d (%.0fs)" % (n, p, n - p, time.time() - t0))
    return 0 if n and p == n else 1


if __name__ == "__main__":
    sys.exit(main())
