#!/usr/bin/env python3
"""shootout.py — the cross-language memory SHOOTOUT at the diagnostic scales: every port of every workload (C, Rust,
Go, Java, Node, Clojure, VS on wasmtime) at the scale diag.py runs the VS row at, on ONE vehicle — the child's own
rusage maxrss (os.wait4; one fresh process per run, nothing inherited), wall, exit code, stdout sha256 against the C
port at the same scale. One JSONL line a run.

  shootout.py --tree <repo> --label <name> [--rows a,b,...] [--langs c,rust,go,java,node,clojure,vs]
              [--out <dir>] [--work <dir>] [--reps N] [--timeout S]

Vehicle label `rusage-maxrss/this-box` — NOT the matrix's cgroup peak (the matrix chapter's row-scale cells live on
j.slaa.us under BenchExec); the two tables are never merged. Build vehicles follow the workloads README: C `gcc -O3`,
Rust `rustc -O`, Go `go build`, Java `javac --release 21`, Node the system node, Clojure the CLI (`clojure -M f.clj`),
VS the tree's own `vs compile`, run two ways: `vs` = ahead-of-time (`wasmtime compile` at build, as gcc/rustc/go
compile at build; run `--allow-precompiled`) and `vs-jit` = the module compiled by Cranelift at load, cold cache (the
diag vehicle). Peaks are read by `rss_measure` (rss_measure.c), a ~1 MiB forking parent, so native peaks read true. Default runtime settings everywhere (no heap flags, no GOGC): the
matrix's rules-faithful discipline. A language whose toolchain this box lacks is recorded `toolchain-unavailable` per
row — never silently absent. Verdicts come from the JSONL, never from prose.
"""
import argparse, glob, hashlib, json, os, shutil, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from diag import ROWS, sha, now, et, WT

LANGS = ["c", "rust", "go", "java", "node", "clojure", "vs", "vs-jit"]
WT_AOT = [w for w in WT if w not in ("-C", "cache=n")]   # a precompiled module: no compile at load, the cache is moot
# rows with no cross-language meaning are left out: micro-ops (a VS-only instrument suite), alloc-pattern (C allocator
# variants vs the VS slab; the C row is a glibc control, kept)
SHOOTOUT_ROWS = [r for r in ROWS if r not in ("micro-ops",)]

RSS_MEASURE = None   # set in main(): the compiled rss_measure launcher

def run_measured(cmd, cwd, timeout, stdin=None):
    """one child under rss_measure (a ~1 MiB forking parent): (rc, wall, maxrss_bytes, stdout_bytes, stderr_tail, term)"""
    stats = os.path.join(cwd, ".stats")
    with open(os.path.join(cwd, ".stdout"), "wb") as so, open(os.path.join(cwd, ".stderr"), "wb") as se:
        subprocess.run([RSS_MEASURE, stats, str(timeout), "--"] + cmd, cwd=cwd, stdout=so, stderr=se,
                       stdin=stdin if stdin else subprocess.DEVNULL)
    rc, wall_ns, kb, term = open(stats).read().split()
    rc = int(rc); wall = int(wall_ns) / 1e9
    out = open(os.path.join(cwd, ".stdout"), "rb").read(); err = open(os.path.join(cwd, ".stderr"), "rb").read()
    if term == "ok" and rc != 0: term = "wasm_trap" if (b"wasm trap" in err or rc == 134) else "error"
    return rc, wall, int(kb) * 1024, out, err[-600:].decode("latin1"), term

def ver(cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        line = (r.stdout + r.stderr).strip().splitlines()
        line = [l for l in line if "JAVA_TOOL_OPTIONS" not in l]
        return line[0][:80] if line else "?"
    except Exception as e:
        return None

def toolchains(tree):
    t = {"c": ver(["gcc", "--version"]), "rust": ver(["rustc", "--version"]), "go": ver(["go", "version"]),
         "java": ver(["java", "-version"]), "node": ver(["node", "--version"]), "clojure": None,
         "vs": ver(["wasmtime", "--version"]), "vs-jit": ver(["wasmtime", "--version"])}
    if shutil.which("clojure") and glob.glob(os.path.expanduser("~/.m2/repository/org/clojure/clojure/*/*.jar")):
        t["clojure"] = "clojure CLI " + (ver(["clojure", "-Sdescribe"]) or "")
    return t

def port(wl, row, lang, exts):
    d = os.path.join(wl, row, lang)
    if not os.path.isdir(d): return None
    fs = sorted(f for f in os.listdir(d) if any(f.endswith(e) for e in exts) and not f.startswith("."))
    if lang == "rust" and row == "1brc": fs = [f for f in fs if f == "rsfast.rs"] or fs
    return os.path.join(d, fs[0]) if fs else None

def build(lang, src, bdir, row):
    """returns (argv-prefix, cwd-for-run or None, build_seconds, error)"""
    t0 = time.monotonic(); stem = os.path.splitext(os.path.basename(src))[0]; out = os.path.join(bdir, lang, row)
    os.makedirs(out, exist_ok=True); env = dict(os.environ)
    if lang == "c":
        exe = os.path.join(out, stem); libs = ["-lm", "-lpthread"] + (["-lpcre2-8"] if row == "regex-redux" else [])
        r = subprocess.run(["gcc", "-O3", "-I", os.path.dirname(src), "-o", exe, src] + libs, capture_output=True, text=True)
        return ([exe], None, time.monotonic() - t0, r.stderr[-400:] if r.returncode else None)
    if lang == "rust":
        exe = os.path.join(out, stem)
        r = subprocess.run(["rustc", "-O", "-o", exe, src], capture_output=True, text=True)
        return ([exe], None, time.monotonic() - t0, r.stderr[-400:] if r.returncode else None)
    if lang == "go":
        exe = os.path.join(out, stem)
        env.update(GOCACHE=os.path.join(bdir, "gocache"), GOPATH=os.path.join(bdir, "gopath"), GOFLAGS="", GO111MODULE="auto")
        r = subprocess.run(["go", "build", "-o", exe, src], capture_output=True, text=True, env=env)
        return ([exe], None, time.monotonic() - t0, r.stderr[-400:] if r.returncode else None)
    if lang == "java":
        r = subprocess.run(["javac", "--release", "21", "-d", out, src], capture_output=True, text=True)
        err = "\n".join(l for l in r.stderr.splitlines() if "JAVA_TOOL_OPTIONS" not in l)[-400:]
        return (["java", "-cp", out, stem], None, time.monotonic() - t0, err if r.returncode else None)
    if lang == "node":
        return (["node", src], None, 0.0, None)
    if lang == "clojure":
        return (["clojure", "-M", src], None, 0.0, None)
    raise ValueError(lang)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tree", required=True); ap.add_argument("--label", required=True)
    ap.add_argument("--rows", default=",".join(SHOOTOUT_ROWS)); ap.add_argument("--langs", default=",".join(LANGS))
    ap.add_argument("--out", default=None); ap.add_argument("--work", default=None)
    ap.add_argument("--reps", type=int, default=1); ap.add_argument("--timeout", type=int, default=600)
    ap.add_argument("--unavailable-reason", action="append", default=[], help="lang=why (recorded on toolchain-unavailable rows)")
    a = ap.parse_args()
    reasons = dict(x.split("=", 1) for x in a.unavailable_reason)
    tree = os.path.abspath(a.tree); vs = os.path.join(tree, "vs"); wl = os.path.join(vs, "bench", "membench", "workloads")
    work = os.path.abspath(a.work or os.path.join(vs, ".work", "shootout", a.label))
    out = os.path.abspath(a.out or os.path.join(tree, "docs/port-gap-closure/coordination/data/membench-fix-integrator/shootout"))
    os.makedirs(out, exist_ok=True)
    inputs = os.path.join(work, "inputs"); bdir = os.path.join(work, "build"); wasm = os.path.join(work, "vs-wasm")
    for d in (inputs, bdir, wasm): os.makedirs(d, exist_ok=True)
    global RSS_MEASURE
    RSS_MEASURE = os.path.join(bdir, "rss_measure")
    r = subprocess.run(["gcc", "-O2", "-o", RSS_MEASURE, os.path.join(os.path.dirname(os.path.abspath(__file__)), "rss_measure.c")], capture_output=True, text=True)
    if r.returncode: sys.exit("rss_measure did not build: " + r.stderr)
    head = subprocess.run(["git", "-C", tree, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    builder_sha = sha(open(os.path.join(vs, "src/vs/kernel/wasm/valuescript.wasm"), "rb").read())
    tc = toolchains(tree); rec_path = os.path.join(out, f"{a.label}.jsonl")
    print(f"shootout {a.label}: tree {head[:12]} builder {builder_sha[:16]} -> {rec_path} ({et()})", flush=True)
    for k, v in tc.items(): print(f"  toolchain {k:8s} {v}", flush=True)
    langs = a.langs.split(",")

    # inputs, generated by the C ports (as diag.py does)
    fasta_pre, _, _, e = build("c", os.path.join(wl, "fasta/c/fasta.c"), bdir, "fasta-gen")
    def input_file(spec):
        if spec is None: return None
        kind, n = spec
        if kind == "fasta":
            f = os.path.join(inputs, f"fasta-{n}.txt")
            if not os.path.exists(f):
                with open(f, "wb") as fh: subprocess.run(fasta_pre + [str(n)], stdout=fh, check=True)
            return f
        if kind == "file":
            f = os.path.join(inputs, n)
            if not os.path.exists(f): shutil.copy(os.path.join(wl, "kostya-brainfuck", n), f)
            return f
        if kind == "json":
            f = os.path.join(inputs, f"input-{n}.json")
            if not os.path.exists(f):
                g, _, _, _ = build("c", os.path.join(wl, "json/gen.c"), bdir, "json-gen")
                subprocess.run(g + [str(n)], stdout=open(f + ".aggregates.txt", "wb"), check=True, cwd=inputs)
            return f
        if kind == "1brc":
            f = os.path.join(inputs, f"measurements-{n}.txt")
            if not os.path.exists(f):
                g, _, _, _ = build("c", os.path.join(wl, "1brc/gen.c"), bdir, "1brc-gen")
                subprocess.run(g + [str(n)], stdout=subprocess.DEVNULL, check=True, cwd=inputs)
            return f

    EXTS = {"c": [".c"], "rust": [".rs"], "go": [".go"], "java": [".java"], "node": [".js", ".mjs"], "clojure": [".clj"]}
    for row in a.rows.split(","):
        vsrc, csrc, args, inspec, oshape = ROWS[row]
        inp = input_file(inspec); base = os.path.basename(inp) if inp else None
        # the oracle: the C port at this scale
        oracle = None
        cpre, _, _, cerr = build("c", os.path.join(wl, csrc), bdir, row) if csrc else (None, None, 0, "no C port")
        if cpre and not cerr:
            if oshape == "argv": r = subprocess.run(cpre + args, capture_output=True, cwd=inputs)
            elif oshape == "stdin": r = subprocess.run(cpre, stdin=open(inp, "rb"), capture_output=True, cwd=inputs)
            elif oshape == "file": r = subprocess.run(cpre + [base], capture_output=True, cwd=inputs)
            elif oshape == "1brc": r = subprocess.run(cpre + [base, "--workers", "1"], capture_output=True, cwd=inputs)
            if oshape == "1brc" and r.returncode == 0: r.stdout = r.stdout.split(b"\n")[0] + b"\n"
            oracle = sha(r.stdout) if r.returncode == 0 else f"C-rc{r.returncode}"
        for lang in langs:
            base_rec = dict(row=row, lang=lang, label=a.label, tree=head, vehicle="rusage-maxrss/this-box",
                            toolchain=tc.get(lang), oracle_sha256=oracle, at=now())
            if lang not in ("vs", "vs-jit") and tc.get(lang) is None:
                open(rec_path, "a").write(json.dumps(dict(base_rec, stage="toolchain-unavailable", reason=reasons.get(lang))) + "\n")
                print(f"  {row:19s} {lang:8s} toolchain-unavailable", flush=True); continue
            # build
            if lang in ("vs", "vs-jit"):
                w = os.path.join(wasm, f"{row}.wasm"); clog = os.path.join(wasm, f"{row}.compile.log"); t0 = time.monotonic()
                if not os.path.exists(w):
                    with open(clog, "w") as lg:
                        r = subprocess.run(["node", os.path.join(vs, "bin/vs"), "compile", os.path.join(wl, vsrc), "-o", w], stdout=lg, stderr=lg, cwd=tree)
                    berr = open(clog).read()[-400:] if (r.returncode or not os.path.exists(w)) else None
                else: berr = None
                if lang == "vs" and not berr:   # ahead-of-time: wasmtime compile at build (what gcc/rustc/go do), run precompiled
                    cw = os.path.join(wasm, f"{row}.cwasm")
                    r = subprocess.run(["wasmtime", "compile", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", w, "-o", cw], capture_output=True, text=True)
                    berr = r.stderr[-400:] if r.returncode else None
                    pre = WT_AOT + ["--allow-precompiled"] + (["--dir", ".::/"] if inp else []) + [cw, "--"]
                else:
                    pre = WT + (["--dir", ".::/"] if inp else []) + [w, "--"]   # cold JIT: -C cache=n, the diag vehicle
                bsecs = time.monotonic() - t0
            else:
                src = port(wl, row, lang, EXTS[lang])
                if not src:
                    open(rec_path, "a").write(json.dumps(dict(base_rec, stage="no-port")) + "\n")
                    print(f"  {row:19s} {lang:8s} no port", flush=True); continue
                pre, _, bsecs, berr = build(lang, src, bdir, row)
            if berr:
                open(rec_path, "a").write(json.dumps(dict(base_rec, stage="build", build_s=round(bsecs, 1), err=berr)) + "\n")
                print(f"  {row:19s} {lang:8s} BUILD FAILED {berr[-160:]!r}", flush=True); continue
            # argv + stdin by oracle shape
            stdin_f = None
            if oshape == "argv": vargs = args
            elif oshape == "stdin":
                if lang in ("vs", "vs-jit"): vargs = [base] + args
                else: vargs = args; stdin_f = inp
            elif oshape == "file": vargs = [base] + args
            elif oshape == "1brc": vargs = [base] + (["--workers", "1"] if lang in ("c", "rust", "node") else [])
            else: vargs = ([base] if inp else []) + args
            cmd = pre + vargs
            for rep in range(a.reps):
                l0 = os.getloadavg()[0]
                rc, wall, peak, outb, errt, term = run_measured(cmd, inputs, a.timeout, stdin=open(stdin_f, "rb") if stdin_f else None)
                osha = sha(outb.split(b"\n")[0] + b"\n") if oshape == "1brc" else sha(outb)
                ok = (osha == oracle) if (oracle and not oracle.startswith("C-rc")) else (rc == 0)
                rec = dict(base_rec, rep=rep, rc=rc, termination=term, wall_s=round(wall, 3), peak_rss_bytes=peak,
                           peak_rss_mib=round(peak / 2**20, 1), stdout_sha256=osha, ok=ok, stdout_bytes=len(outb),
                           build_s=round(bsecs, 1), load1_before=round(l0, 2), stderr_tail=errt if (rc or not ok) else "",
                           args=vargs, at=now())
                if lang in ("vs", "vs-jit"): rec["builder_sha256"] = builder_sha
                open(rec_path, "a").write(json.dumps(rec) + "\n")
                print(f"  {row:19s} {lang:8s} rep{rep} rc={rc:<3} {term:9s} peak={rec['peak_rss_mib']:8.1f} MiB wall={wall:7.2f}s ok={ok} ({et()})", flush=True)

if __name__ == "__main__": main()
