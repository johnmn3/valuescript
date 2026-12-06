#!/usr/bin/env python3
"""The sister slice in the ONE-THREAD binding (TOPOLOGY.md): the TeaVM sister instantiated inside the VS seat's own
process by its embedder (src/hosts/teavm-sister/vs_host.py) and pumped only from the VS program's await
(cohost.bodies/pump!, doorbell op 14) — no second process. Same call as slice_test.py — java.lang.Long/toBinaryString 42
over the cohost.bodies mailbox in the shared eve domain — and the same answer, JVM Clojure 1.12.0's "101010".

  SISTER_IMAGE=<route2 body classes.wasm> [CALL2_WASM=<compiled call2.vs>] python3 test/hosts/sister/inmodule_test.py
"""
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.realpath(__file__))
VS = os.path.realpath(os.path.join(HERE, "..", "..", ".."))
HOSTPY = os.path.join(VS, "src", "hosts", "teavm-sister", "vs_host.py")
PROG = os.path.join(VS, "test", "hosts", "sister", "probes", "call2.vs")
JVM = '"101010"'   # JVM Clojure 1.12.0: (prn (Long/toBinaryString 42)), measured 2026-11-22 ET

checks = []


def check(what, ok, detail=""):
    checks.append(ok)
    print(("PASS " if ok else "FAIL ") + what + ("" if ok else " :: " + str(detail)[-2000:]), flush=True)


def main():
    img = os.environ.get("SISTER_IMAGE")
    if not img or not os.path.exists(img):
        print("SISTER_IMAGE names no image")
        return 2
    wasm = os.environ.get("CALL2_WASM") or os.path.join(tempfile.mkdtemp(prefix="sister-call2-"), "call2.wasm")
    if not os.path.exists(wasm):
        r = subprocess.run([os.path.join(VS, "bin", "vs"), "compile", PROG, "-o", wasm], capture_output=True)
        check("call2.vs compiles", r.returncode == 0 and os.path.exists(wasm), (r.stdout + r.stderr)[-1500:])
        if not os.path.exists(wasm):
            return 1
    root = os.path.realpath(tempfile.mkdtemp(prefix="sister-inmodule-"))
    os.makedirs(os.path.join(root, "mb"), exist_ok=True)
    body = '{:dir "mb" :body :teavm :peer :vs :role "sister" :tag 42 :expect 1}'
    t0 = time.time()
    p = subprocess.run([sys.executable, "-I", HOSTPY, "--sister", img, "--sister-body", body, "--eve-root", root,
                        "--env", "SISTER_ROOT=" + root, wasm],
                       capture_output=True, timeout=int(os.environ.get("SLICE_TIMEOUT", "900")))
    out = p.stdout.decode("utf-8", "replace")
    err = p.stderr.decode("utf-8", "replace")
    print("--- one process (rc %s)\n%s\n--- stderr\n%s" % (p.returncode, out[-4000:], err[-4000:]))
    call = [l for l in out.splitlines() if l.startswith("VS-CALL ")]
    check("one process: the sister was instantiated inside the VS seat's process", "sister instantiated inside" in err,
          err)
    check("the VS seat posted to the sister's inbox", "VS-POSTED " in out, out)
    check("the sister booted on the first pump (SISTER-READY)", "SISTER-READY" in out, out)
    check("the sister served the request on a pump (SISTER-TURN served= 1)", "SISTER-TURN served= 1" in out, out)
    check("VS's answer equals JVM Clojure 1.12.0's %s" % JVM, bool(call) and call[0][8:] == JVM, call or out)
    n = len(checks)
    ok = sum(1 for c in checks if c)
    print("HOST-TEST: sister-inmodule checks=%d pass=%d fail=%d (%.0fs)" % (n, ok, n - ok, time.time() - t0))
    return 0 if n and ok == n else 1


if __name__ == "__main__":
    sys.exit(main())
