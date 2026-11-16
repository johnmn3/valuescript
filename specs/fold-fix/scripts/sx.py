#!/usr/bin/env python3
"""sx.py — one-shot driver for THE SESSION of a dev image (procedure.md §1): start vs-embed on the image, send each
item as one `eval` request fenced by a `stat`, print every row of the request, exit.

  sx.py [--img <wasm>] [--cap <sec/eval>] [--total <sec>] [--rows] item...

  item:  path.vs          every top-level form of the file is ONE request each (comment/string-aware split)
         whole:path.vs    the whole file text as ONE request
         -e '<text>'      the text as one request

Rows printed per request: `R` (the answer) and `E` (the error) in full; with --rows every other row kind too.
A closed stdout (trap) or a timeout prints the embedder's stderr tail and stops. The compiled image is cached per
image digest beside the work dir (vs-embed --cwasm), so a second start costs the instantiate only.
"""
import hashlib, os, subprocess, sys, threading, time

EMBED = os.environ.get("SX_EMBED", "/home/user/wt-specs/vs/term/hosts/c/vs-embed")
img = os.environ.get("SX_IMG", "/home/user/build/impl/link/byform.wasm")
cap, total, show_rows = 12.0, 17.0, False
items = []
a = sys.argv[1:]
while a:
    x = a.pop(0)
    if x == "--img": img = a.pop(0)
    elif x == "--cap": cap = float(a.pop(0))
    elif x == "--total": total = float(a.pop(0))
    elif x == "--rows": show_rows = True
    elif x == "-e": items.append(("e", a.pop(0)))
    elif x.startswith("whole:"): items.append(("whole", x[6:]))
    elif x.startswith("sweep:"): items.append(("sweep", x[6:]))
    elif x.startswith("def:"): items.append(("def", x[4:]))
    else: items.append(("file", x))


def split_forms(text):
    forms, depth, start = [], 0, None
    instr = esc = comment = False
    opens, closes = "([{", ")]}"
    for j, ch in enumerate(text):
        if comment:
            if ch == "\n": comment = False
            continue
        if start is None:
            if ch == ';': comment = True
            elif ch in opens: start, depth = j, 1
            continue
        if instr:
            if esc: esc = False
            elif ch == '\\': esc = True
            elif ch == '"': instr = False
            continue
        if ch == ';': comment = True
        elif ch == '"': instr = True
        elif ch == '\\': pass
        elif ch in opens: depth += 1
        elif ch in closes:
            depth -= 1
            if depth == 0:
                forms.append(text[start:j + 1]); start = None
    return forms


import re as _re


def sweep_forms(text):
    # one (declare ...) naming every top-level def/defn of the file, then the file's own top-level (declare ...) forms:
    # THE SESSION resolves only what it compiled, so an image sibling a new form names is declared first
    names = []
    for m in _re.finditer(r"^\((?:defn-|defn|defonce|def)\s+(?:\^\S+\s+|\^\{[^}]*\}\s+)*([A-Za-z0-9_\-\+\*\?!<>=/\.']+)", text, _re.M):
        if m.group(1) not in names: names.append(m.group(1))
    out = []
    if names: out.append("(declare " + " ".join(names) + ")")
    for f in split_forms(text):
        if f.startswith("(declare "): out.append(f)
    return out


def named_form(text, name):
    for f in split_forms(text):
        m = _re.match(r"\((?:defn-|defn|defonce|def)\s+(?:\^\S+\s+)*" + _re.escape(name) + r"[\s\)]", f)
        if m: return f
    sys.exit(f"sx: no top-level def named {name}")


reqs = []
for kind, v in items:
    if kind == "e": reqs.append(("-e", v))
    elif kind == "whole": reqs.append((os.path.basename(v), open(v).read()))
    elif kind == "sweep":
        for k, f in enumerate(sweep_forms(open(v).read())): reqs.append((f"sweep:{os.path.basename(v)}#{k}", f))
    elif kind == "def":
        path, name = v.rsplit(":", 1); reqs.append((f"def:{name}", named_form(open(path).read(), name)))
    else:
        for k, f in enumerate(split_forms(open(v).read())):
            reqs.append((f"{os.path.basename(v)}#{k}", f))

sha = hashlib.sha256(open(img, "rb").read()).hexdigest()[:16]
work = os.path.join(os.path.dirname(img), "sx"); os.makedirs(os.path.join(work, "ses"), exist_ok=True)
errp = os.path.join(work, "stderr.log")
errf = open(errp, "w")
t_start = time.time()
p = subprocess.Popen([EMBED, "--exec-load", "abi", "--cwasm", os.path.join(work, f"dev-{sha}.cwasm"),
                      "--dir", os.path.join(work, "ses") + "::/", img, "session"] + os.environ.get("SX_WORDS", "exec lazy print").split() + ["session.vs"],
                     stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errf, text=True, bufsize=1,
                     errors="replace")
rid = 1


def one(label, payload):
    global rid
    i = rid; rid += 2
    box = {}

    def reader():
        while True:
            line = p.stdout.readline()
            if not line:
                box["how"] = "STDOUT-CLOSED"; return
            parts = line.rstrip("\n").split(" ", 7)
            if len(parts) >= 2 and parts[1] == str(i):
                if parts[0] in ("R", "E"):
                    print(f"  {parts[0]} {parts[7] if len(parts) > 7 else line.strip()}", flush=True)
                elif show_rows:
                    print(f"  . {line.rstrip()[:200]}", flush=True)
            elif show_rows and len(parts) >= 2 and parts[0] != "S":
                print(f"  ? {line.rstrip()[:200]}", flush=True)
            elif line.startswith("DBG"):
                print(f"  | {line.rstrip()[:300]}", flush=True)
            if len(parts) >= 2 and parts[0] == "S" and parts[1] == str(i + 1):
                box["how"] = "ok"; return

    th = threading.Thread(target=reader, daemon=True); th.start()
    data = payload.encode()
    t0 = time.time()
    try:
        p.stdin.write(f"eval {i} {len(data)}\n"); p.stdin.write(payload); p.stdin.flush()
        p.stdin.write(f"stat {i+1} 0\n"); p.stdin.flush()
    except BrokenPipeError:
        box["how"] = "WRITE-BROKEN"
    left = max(0.5, min(cap, total - (time.time() - t_start)))
    th.join(left)
    how = box.get("how", f"TIMEOUT>{left:.0f}s")
    head = " ".join(payload[:70].split())
    print(f"[{label}] {how} {time.time()-t0:.2f}s  {head}", flush=True)
    return how == "ok"


ok = True
for label, payload in reqs:
    if not one(label, payload):
        ok = False
        break
spool = os.environ.get("SX_SPOOL")
if ok and spool:
    os.makedirs(spool, exist_ok=True)
    print(f"SX SERVING {spool}", flush=True)
    n = 0
    idle_t0 = time.time()
    while ok and not os.path.exists(os.path.join(spool, "quit")) and time.time() - idle_t0 < float(os.environ.get("SX_IDLE", "1500")):
        rp = os.path.join(spool, f"req-{n}.vs")
        if not os.path.exists(rp + ".ready"):
            time.sleep(0.15); continue
        outp = os.path.join(spool, f"out-{n}.txt")
        real = sys.stdout
        t_start = time.time()   # the per-request budget restarts
        with open(outp, "w") as fo:
            sys.stdout = fo
            try:
                text = open(rp).read()
                forms = [text] if text.startswith(";;!whole") else split_forms(text)
                for k, f in enumerate(forms):
                    if not one(f"req{n}#{k}", f):
                        ok = False; break
            finally:
                sys.stdout = real
        open(os.path.join(spool, f"done-{n}"), "w").write("1")
        n += 1; idle_t0 = time.time()
try:
    p.stdin.close()
except Exception:
    pass
if not ok:
    try: p.kill()
    except Exception: pass
    errf.flush()
    tail = open(errp, errors="replace").read()[-1500:]
    print("--- embedder stderr tail ---\n" + tail)
else:
    try: p.wait(timeout=3)
    except Exception: p.kill()
print(f"SX {'DONE' if ok else 'STOPPED'} total {time.time()-t_start:.2f}s")
