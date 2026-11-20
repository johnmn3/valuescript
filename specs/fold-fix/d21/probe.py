#!/usr/bin/env python3
# probe.py — D21 re-derivation: par-xf-apply over vector/range sources in a
# session on the pair-6 image (builder fff078ba), via the C embedder's
# session protocol (same wire format as impl-tests/session_tests.py).
# usage: probe.py <embed> <img> <ses-dir>
import subprocess, sys, threading

embed, img, sesdir = sys.argv[1], sys.argv[2], sys.argv[3]
p = subprocess.Popen([embed, "--exec-load", "abi", "--dir", sesdir + "::/", img,
                      "session", "exec", "lazy", "session.vs"],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                     stderr=subprocess.DEVNULL, text=True, bufsize=1)
_id = [1]

def _req_inner(payload, box):
    i = _id[0]; _id[0] += 2
    data = payload.encode()
    try:
        p.stdin.write(f"eval {i} {len(data)}\n"); p.stdin.write(payload); p.stdin.flush()
        p.stdin.write(f"stat {i+1} 0\n"); p.stdin.flush()
    except BrokenPipeError:
        box.append((None, "embed stdin closed")); return
    ans, err = None, None
    while True:
        line = p.stdout.readline()
        if not line:
            box.append((None, "embed stdout closed")); return
        parts = line.rstrip("\n").split(" ", 7)
        if len(parts) >= 2 and parts[1] == str(i):
            if parts[0] == "R":
                ans = parts[7] if len(parts) > 7 else ""
            elif parts[0] == "E":
                err = parts[7] if len(parts) > 7 else line.strip()
        if len(parts) >= 2 and parts[0] == "S" and parts[1] == str(i + 1):
            break
    box.append((ans, err))

def req(payload, cap=60):
    box = []
    t = threading.Thread(target=_req_inner, args=(payload, box), daemon=True)
    t.start(); t.join(cap)
    if t.is_alive():
        print(f"PROBE: TIMEOUT>{cap}s on {payload[:80]!r}", flush=True)
        try: p.kill()
        except Exception: pass
        sys.exit(1)
    return box[0] if box else (None, "no result")

CASES = [
    ("sanity", "(+ 1 2)", "3"),
    ("vec-stateless-small",
     "(vec (par-xf-apply (comp (map inc) (filter odd?)) [0 1 2 3 4 5 6 7 8 9]))",
     "[1 3 5 7 9]"),
    ("range-stateless-small",
     "(vec (par-xf-apply (comp (map inc) (filter odd?)) (range 10)))",
     "[1 3 5 7 9]"),
    ("range-stateless-5000-eq",
     "(= (sequence (comp (map inc) (filter odd?)) (range 5000)) (par-xf-apply (comp (map inc) (filter odd?)) (range 5000)))",
     "true"),
    ("vec-stateless-5000-eq",
     "(= (sequence (comp (map inc) (filter odd?)) (vec (range 5000))) (par-xf-apply (comp (map inc) (filter odd?)) (vec (range 5000))))",
     "true"),
    ("vec-dedupe",
     "(vec (par-xf-apply (dedupe) [1 1 2 2 3 1 1]))",
     "[1 2 3 1]"),
    ("vec-distinct-eq",
     "(= (sequence (distinct) (vec (concat (range 1000) (range 1000)))) (par-xf-apply (distinct) (vec (concat (range 1000) (range 1000)))))",
     "true"),
    ("range-distinct-inc-eq",
     "(= (sequence (comp (map inc) (distinct)) (range 3000)) (par-xf-apply (comp (map inc) (distinct)) (range 3000)))",
     "true"),
    ("range-take3",
     "(vec (par-xf-apply (take 3) (range 1000)))",
     "[0 1 2]"),
    ("range-take-while-eq",
     "(= (sequence (take-while #(< % 5)) (range 100)) (par-xf-apply (take-while #(< % 5)) (range 100)))",
     "true"),
    ("vec-empty",
     "(vec (par-xf-apply (map inc) []))",
     "[]"),
    ("range-empty",
     "(vec (par-xf-apply (map inc) (range 0)))",
     "[]"),
]

fails = 0
for name, form, want in CASES:
    out, err = req(form)
    if err is not None:
        print(f"CASE {name}: ERROR {str(err)[:300]}")
        fails += 1
    elif (out or "").strip() == want:
        print(f"CASE {name}: OK -> {out.strip()[:80]}")
    else:
        print(f"CASE {name}: WRONG-ANSWER got {str(out)[:200]!r} want {want!r}")
        fails += 1
print(f"PROBE-DONE fails={fails} of {len(CASES)}")
try:
    p.stdin.close()
except Exception:
    pass
