#!/usr/bin/env python3
"""The basilisp slice (stream 6, item 3): one VS program in the primary seat makes one basilisp-only call —
(python/hex 255) — answered by the basilisp body over the cohost.bodies mailbox in shared Eve memory, checked against
basilisp 0.5.1's own "0xff".

  VS seat:     test/hosts/sister/probes/lpy1.vs, compiled by `vs compile`, run under vs-eve-host (src/hosts/eve-mmap): it
               joins/creates the domain <root>/mb/prog-0001 (vs.eve-disk), posts the request, awaits the reply.
  lpy seat:    src/hosts/lpy/body.lpy on basilisp 0.5.1 / CPython 3.13 for WASI (src/hosts/lpy: rebuild.sh, SOURCES),
               running eve's :lpy-wasi row under src/hosts/lpy/lpy_host.py (src/hosts/lpy/lpy-eve.sh): its eve region is
               the host's MAP_SHARED mapping of the same domain files, its atomics libatomic's — the request and reply
               are Eve values in the domain both seats map.

The process binding (two processes, one domain): the VS seat creates the domain and posts first; the body starts on its
VS-POSTED line (one creator per domain).

  LPY1_WASM=<compiled lpy1.wasm> python3 test/hosts/sister/lpy_slice_test.py
"""
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))
VS = os.path.realpath(os.path.join(HERE, "..", "..", ".."))
HOST = os.path.join(VS, ".work", "eve-mmap", "vs-eve-host")
LPY = os.path.join(VS, "src", "hosts", "lpy", "lpy-eve.sh")
BODY = os.path.join(VS, "src", "hosts", "lpy", "body.lpy")
PROG = os.path.join(VS, "test", "hosts", "sister", "probes", "lpy1.vs")
REF = '"0xff"'   # basilisp 0.5.1: (prn (python/hex 255)), measured 2026-11-23 ET natively and on CPython-WASI

checks = []


def check(what, ok, detail=""):
    checks.append(ok)
    print(("PASS " if ok else "FAIL ") + what + ("" if ok else " :: " + str(detail)[-1500:]), flush=True)


def main():
    if not os.path.exists(HOST):
        subprocess.run(["bash", os.path.join(VS, "src", "hosts", "eve-mmap", "build")], check=True)
    wasm = os.environ.get("LPY1_WASM") or os.path.join(tempfile.mkdtemp(prefix="sister-lpy1-"), "lpy1.wasm")
    if not os.path.exists(wasm):
        r = subprocess.run([os.path.join(VS, "bin", "vs"), "compile", PROG, "-o", wasm], capture_output=True)
        check("lpy1.vs compiles", r.returncode == 0 and os.path.exists(wasm), (r.stdout + r.stderr)[-1500:])
        if not os.path.exists(wasm):
            return 1
    root = tempfile.mkdtemp(prefix="sister-lpy-root-")
    os.makedirs(os.path.join(root, "mb"), exist_ok=True)
    t0 = time.time()
    vs = subprocess.Popen([HOST, "--env", "SISTER_ROOT=" + root, "--eve-root", root, wasm],
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    head = []
    for line in iter(vs.stdout.readline, b""):
        head.append(line)
        if line.startswith(b"VS-POSTED"):
            break
    body = subprocess.Popen(["bash", LPY, root, BODY, root, "mb", "1", os.environ.get("LPY_TURNS", "3000"), "100"],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    try:
        vo, _ = vs.communicate(timeout=int(os.environ.get("SLICE_TIMEOUT", "1500")))
    except subprocess.TimeoutExpired:
        vs.kill()
        vo, _ = vs.communicate()
    try:
        bo, _ = body.communicate(timeout=300)
    except subprocess.TimeoutExpired:
        body.kill()
        bo, _ = body.communicate()
    vo = (b"".join(head) + vo).decode("utf-8", "replace")
    bo = bo.decode("utf-8", "replace")
    print("--- VS seat (rc %s)\n%s\n--- lpy seat (rc %s)\n%s" % (vs.returncode, vo[-3000:], body.returncode, bo[-6000:]))
    call = [l for l in vo.splitlines() if l.startswith("VS-CALL ")]
    check("the VS seat posted to the basilisp body's inbox", "VS-POSTED " in vo, vo)
    check("the body opened the mailbox in Eve memory (LPY-READY)", "LPY-READY" in bo, bo)
    check("the body served the request (LPY-DONE)", "LPY-DONE" in bo, bo)
    check("VS's answer equals basilisp 0.5.1's %s" % REF, bool(call) and call[0][8:] == REF, call or vo)
    n = len(checks)
    p = sum(1 for c in checks if c)
    print("HOST-TEST: lpy checks=%d pass=%d fail=%d (%.0fs)" % (n, p, n - p, time.time() - t0))
    return 0 if n and p == n else 1


if __name__ == "__main__":
    sys.exit(main())
