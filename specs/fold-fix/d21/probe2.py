#!/usr/bin/env python3
# probe2.py — D21 drill-down: if probe.py shows a failure, localize it inside
# vs.core in the same session vehicle (pair-6 image). Prints raw answers.
# usage: probe2.py <embed> <img> <ses-dir>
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
        print(f"PROBE2: TIMEOUT>{cap}s on {payload[:80]!r}", flush=True)
        try: p.kill()
        except Exception: pass
        sys.exit(1)
    return box[0] if box else (None, "no result")

FORMS = [
    "(in-ns 'vs.core)",
    "(prog-h-xf-recipe (comp (map inc) (filter odd?)))",
    "(prog-h-gen-kind (range 10))",
    "(prog-h-gen-kind [1 2 3])",
    "(count (prog-h-fold-apply-chunks [1 2 3 4 5]))",
    "(prog-h-fold-apply-chunks [1 2 3 4 5])",
    "(count (prog-h-fold-apply-chunks (range 10)))",
    "(prog-h-fold-apply-chunks (range 10))",
    "(split [1 2 3 4 5] 2)",
    "(split (range 10) 3)",
    "(prog-h-fold-slices-of nil (range 10))",
    "(prog-h-fold-slices-of nil [1 2 3 4 5])",
    "(prog--available-processors--0)",
    "(prog--thread-pmap-chunks--2 (fn [c] (vec c)) [[1 2] [3 4]])",
    "(in-ns 'user)",
]
for form in FORMS:
    out, err = req(form)
    if err is not None:
        print(f"FORM {form}\n  -> ERROR {str(err)[:300]}")
    else:
        print(f"FORM {form}\n  -> {str(out)[:300]}")
print("PROBE2-DONE")
try:
    p.stdin.close()
except Exception:
    pass
