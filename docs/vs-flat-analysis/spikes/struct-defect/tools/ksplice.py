#!/usr/bin/env python3
"""ksplice.py <kernel.wasm> <skeleton.txt> <names.txt> <out.wasm> <new-fn,new-fn,…> <fn.wat>… — A PROBE KERNEL: the
committed kernel.wasm with the named functions' bodies replaced by, and the new functions appended as, the text the
kernel leg's own transpile emits for them (kdriver.sh: vs-to-wat `fns <i> 1 --light --keystream`).

A measurement instrument, NOT an artifact: it exists so a kernel edit's functions can be EXECUTED (the direct kernel
tests) before the one kernel rebuild. What it is: every function the edit did not touch is the committed binary's own
bytes; each touched or new function is assembled by the same wabt from the same text scripts/kernel-rebuild would
stitch. What it is not: the rebuilt kernel (new functions sit after the committed ones instead of in source order, so
its bytes differ from the real build's), and nothing is landed from it.

How: wasm2wat the committed kernel; give its function and global definitions the source's names, by position — the
skeleton lists every (wasm/defn …) and (wasm/global …) in module order, and the positions are CHECKED against the
binary's own export table before anything is spliced; name the memory `data`; replace / append; wat2wasm; wasm-validate."""
import re, subprocess, sys, os

kernel, skeleton, names_f, out, new_csv = sys.argv[1:6]
frags = sys.argv[6:]
new = [n for n in new_csv.split(",") if n]
FEAT = ["--enable-threads", "--enable-exceptions", "--enable-multi-memory"]
work = os.path.dirname(os.path.abspath(out))

def munge(n):                               # the emitter's own spelling of a source name in WAT text
    return n.replace("-", "_DASH_")
names = [munge(l.strip()) for l in open(names_f) if l.strip()]
new = [munge(n) for n in new]
old_names = [n for n in names if n not in new]
skel = open(skeleton, encoding="utf-8").read()
gnames = [munge(n) for n in re.findall(r"\(wasm/global\s+([^\s)]+)", skel)]

wat = subprocess.run(["wasm2wat", *FEAT, kernel], capture_output=True, text=True, check=True).stdout
lines = wat.split("\n")
top = [i for i, l in enumerate(lines) if l.startswith("  (") and not l.startswith("   ")]
func_at, glob_at = {}, {}
for i in top:
    m = re.match(r"  \(func \(;(\d+);\)", lines[i])
    if m: func_at[int(m.group(1))] = i
    m = re.match(r"  \(global \(;(\d+);\)", lines[i])
    if m: glob_at[int(m.group(1))] = i
nf, ng = len(func_at), len(glob_at)
print(f"KSPLICE committed kernel: {nf} functions, {ng} globals · source (less the {len(new)} new): {len(old_names)} defns, {len(gnames)} globals")
assert nf == len(old_names) + 1, "the binary is not the source's function list + ks_lowered"
assert ng == len(gnames), "the binary's globals are not the source's"

# the position map, checked against the export table
exp_f = {m.group(1): int(m.group(2)) for m in re.finditer(r'\(export "([^"]+)" \(func (\d+)\)\)', wat)}
exp_g = {m.group(1): int(m.group(2)) for m in re.finditer(r'\(export "([^"]+)" \(global (\d+)\)\)', wat)}
bad = [(n, i, old_names.index(munge(n))) for n, i in exp_f.items() if munge(n) in old_names and old_names.index(munge(n)) != i]
unknown = [n for n in exp_f if munge(n) not in old_names and n != "ks_lowered"]
badg = [(n, i) for n, i in exp_g.items() if munge(n) in gnames and gnames.index(munge(n)) != i]
print(f"KSPLICE exports: {len(exp_f)} functions checked against the source order, {len(bad)} out of place, {len(unknown)} not in the source; "
      f"{len(exp_g)} exported globals, {len(badg)} out of place; ks_lowered is function {exp_f.get('ks_lowered')}")
assert not bad and not unknown and not badg, (bad[:3], unknown[:3], badg[:3])
assert exp_f.get("ks_lowered") == nf - 1

def end_of(i):
    j = top.index(i)
    return top[j + 1] if j + 1 < len(top) else len(lines) - 1

frag = {}
for f in frags:
    t = open(f, encoding="utf-8").read().strip()
    m = re.match(r"\(func \$([^\s)]+)", t)
    assert m, f
    # an exported function's text ends with its own (export "n" (func $n)); the committed export section already
    # names a REPLACED function by its position, so that form stays only on a new one
    e = re.search(r'\s*\(export "[^"]+" \(func \$[^\s)]+\)\)$', t)
    if e and m.group(1) not in new: t = t[:e.start()]
    frag[m.group(1)] = t
replaced, appended = [], []
cut = {}                                    # first line -> (end line, replacement text | None)
for n, t in frag.items():
    if n in new: appended.append(n); continue
    i = func_at[old_names.index(n)]
    cut[i] = (end_of(i), "  " + t); replaced.append(n)
last_func_end = end_of(func_at[nf - 1])
outl, i = [], 0
while i < len(lines):
    if i in cut:
        outl.append(cut[i][1]); i = cut[i][0]; continue
    l = lines[i]
    m = re.match(r"  \(func \(;(\d+);\)", l)
    if m and int(m.group(1)) < len(old_names): l = l.replace(f"(func (;{m.group(1)};)", f"(func ${old_names[int(m.group(1))]}", 1)
    m = re.match(r"  \(global \(;(\d+);\)", l)
    if m: l = l.replace(f"(global (;{m.group(1)};)", f"(global ${gnames[int(m.group(1))]}", 1)
    if "(memory (;0;)" in l: l = l.replace("(memory (;0;)", "(memory $data", 1)
    if i == last_func_end and not os.environ.get("KSPLICE_SKIP_NEW"):   # SKIP_NEW: the null test (nothing appended)
        for n in new:
            assert n in frag, f"no fragment for the new function {n}"
            outl.append("  " + frag[n])
    outl.append(l); i += 1
pw = os.path.join(work, "kernel-probe.wat")
open(pw, "w", encoding="utf-8").write("\n".join(outl))
r = subprocess.run(["wat2wasm", *FEAT, pw, "-o", out], capture_output=True, text=True)
if r.returncode != 0:
    print("KSPLICE wat2wasm REFUSED:\n" + r.stderr[:3000]); sys.exit(1)
v = subprocess.run(["wasm-validate", *FEAT, out], capture_output=True, text=True)
print(f"KSPLICE replaced {len(replaced)}: {' '.join(sorted(replaced))}")
print(f"KSPLICE appended {len(appended)}: {' '.join(appended)}")
print(f"KSPLICE wrote {out} ({os.path.getsize(out)} B) · wasm-validate rc {v.returncode} {v.stderr.strip()[:300]}")
sys.exit(v.returncode)
