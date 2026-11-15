#!/usr/bin/env python3
"""diag.py — the SHORT diagnostic memory bench: every VS workload at its README verification scale (seconds to a
few minutes a row), compiled by the tree's own toolchain and run under wasmtime; peak resident bytes from the
child's own rusage (os.wait4 — one fresh wasmtime process per run, so nothing is inherited or accumulated), wall
time, exit code, and the stdout sha256 against the C port at the same scale. A row's record is one JSONL line.

  diag.py --tree <repo> --label <name> [--rows a,b,...] [--out <dir>] [--work <dir>] [--reps N] [--timeout S]
          [--vs-src <dir>]   # compile the VS programs from <dir>/<row>/vs/<file> instead of the workloads' (a rewritten mirror)
          [--aot]            # S2: `vs compile --aot`, run the .cwasm with --allow-precompiled (no Cranelift compile at load)

Vehicle label: `rusage-maxrss/this-box` — NOT the matrix's cgroup peak (this box delegates no cgroup controllers);
before/after comparisons are valid only within this vehicle on one box. Verdicts come from the JSONL, never prose.
"""
import argparse, hashlib, json, os, resource, shutil, subprocess, sys, time
os.environ["TZ"] = "America/New_York"; time.tzset()

# -C cache=n: wasmtime's compile cache (on by default) makes a SECOND run of identical module bytes 60-95 MiB lower
# (Cranelift compiles the module at load; measured 2026-10-26: hello 87.1 MiB cold / 29.8 warm / 28.7 precompiled). Every
# diag record is therefore a COLD run: the peak includes the module's JIT compile. The AOT reading is shootout.py's `vs`.
WT = ["wasmtime", "run", "-C", "cache=n", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y",
      "-W", "max-wasm-stack=67108864"]

# row -> (vs source under workloads/, C source under workloads/, args, input, oracle-shape)
#   input: None | ("fasta", 1000) | ("file", "<name>") | ("json", 2000) | ("1brc", 200000)
#   oracle: "argv" (C takes the same argv) | "stdin" (C reads the input on stdin) | "file" (C takes the file path) | None
ROWS = {
    "fasta":              ("fasta/vs/fasta.vs", "fasta/c/fasta.c", ["1000"], None, "argv"),
    "reverse-complement": ("reverse-complement/vs/reverse-complement.vs", "reverse-complement/c/reverse-complement.c", [], ("fasta", 1000), "stdin"),
    "k-nucleotide":       ("k-nucleotide/vs/k-nucleotide.vs", "k-nucleotide/c/k-nucleotide.c", [], ("fasta", 1000), "stdin"),
    "regex-redux":        ("regex-redux/vs/regex-redux.vs", "regex-redux/c/regex-redux.c", [], ("fasta", 1000), "stdin"),
    "pidigits":           ("pidigits/vs/pidigits.vs", "pidigits/c/pidigits.c", ["1000"], None, "argv"),
    "spectral-norm":      ("spectral-norm/vs/spectral-norm.vs", "spectral-norm/c/spectral-norm.c", ["100"], None, "argv"),
    "n-body":             ("n-body/vs/n-body.vs", "n-body/c/n-body.c", ["1000"], None, "argv"),
    "fannkuch-redux":     ("fannkuch-redux/vs/fannkuch.vs", "fannkuch-redux/c/fannkuch.c", ["9"], None, "argv"),
    "binary-trees":       ("binary-trees/vs/binary-trees.vs", "binary-trees/c/binary-trees.c", ["10"], None, "argv"),
    "sawtooth-churn":     ("sawtooth-churn/vs/sawtooth-churn.vs", "sawtooth-churn/c/sawtooth-churn.c", ["4", "20000"], None, "argv"),
    "kostya-base64":      ("kostya-base64/vs/base64.vs", "kostya-base64/c/base64.c", ["131072", "3"], None, "argv"),
    "kostya-matmul":      ("kostya-matmul/vs/matmul.vs", "kostya-matmul/c/matmul.c", ["101"], None, "argv"),
    "kostya-brainfuck":   ("kostya-brainfuck/vs/brainfuck.vs", "kostya-brainfuck/c/brainfuck.c", [], ("file", "bench-small.b"), "file"),
    "json":               ("json/vs/json.vs", "json/c/json.c", [], ("json", 2000), "file"),
    "1brc":               ("1brc/vs/solution.vs", "1brc/c/cref.c", [], ("1brc", 200000), "1brc"),
    "alloc-pattern":      ("alloc-pattern/vs/alloc_pattern.vs", "alloc-pattern/c/alloc_pattern.c", ["2", "3000"], None, "argv"),
    "micro-ops":          ("micro-ops/vs/opcost2.vs", None, [], None, None),
}

def sha(b): return hashlib.sha256(b).hexdigest()
def now(): return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime()) + "Z"
def et(): return time.strftime("%I:%M:%S %p ET", time.localtime())

def run_measured(cmd, cwd, timeout, stdin=None):
    """one child, its own rusage: (rc, wall, maxrss_bytes, stdout_bytes, stderr_tail, termination)"""
    with open(os.path.join(cwd, ".stdout"), "wb") as so, open(os.path.join(cwd, ".stderr"), "wb") as se:
        t0 = time.monotonic()
        p = subprocess.Popen(cmd, cwd=cwd, stdout=so, stderr=se, stdin=stdin if stdin else subprocess.DEVNULL)
        term = "ok"
        try:
            _, status, ru = os.wait4(p.pid, 0) if timeout is None else _wait_timeout(p, timeout)
        except TimeoutError:
            p.kill(); _, status, ru = os.wait4(p.pid, 0); term = "timeout"
        wall = time.monotonic() - t0
    rc = os.waitstatus_to_exitcode(status) if hasattr(os, "waitstatus_to_exitcode") else status
    out = open(os.path.join(cwd, ".stdout"), "rb").read(); err = open(os.path.join(cwd, ".stderr"), "rb").read()
    if term == "ok" and rc != 0:
        term = "wasm_trap" if (b"wasm trap" in err or rc == 134) else "error"
    return rc, wall, ru.ru_maxrss * 1024, out, err[-600:].decode("latin1"), term

def _wait_timeout(p, timeout):
    deadline = time.monotonic() + timeout
    while True:
        pid, status, ru = os.wait4(p.pid, os.WNOHANG)
        if pid: return pid, status, ru
        if time.monotonic() > deadline: raise TimeoutError
        time.sleep(0.05)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--tree", required=True); ap.add_argument("--label", required=True)
    ap.add_argument("--rows", default=",".join(ROWS)); ap.add_argument("--out", default=None)
    ap.add_argument("--work", default=None); ap.add_argument("--reps", type=int, default=1)
    ap.add_argument("--timeout", type=int, default=900); ap.add_argument("--no-compile", action="store_true")
    ap.add_argument("--vs-src", default=None); ap.add_argument("--aot", action="store_true")
    a = ap.parse_args()
    vs_src = os.path.abspath(a.vs_src) if a.vs_src else None
    WT_RUN = ([w for w in WT if w not in ("-C", "cache=n")] + ["--allow-precompiled"]) if a.aot else WT
    tree = os.path.abspath(a.tree); vs = os.path.join(tree, "vs")
    wl = os.path.join(vs, "bench", "membench", "workloads")
    work = os.path.abspath(a.work or os.path.join(vs, ".work", "diag", a.label))
    out = os.path.abspath(a.out or os.path.join(tree, "docs/port-gap-closure/coordination/data/membench-fix-integrator/diag"))
    os.makedirs(out, exist_ok=True)
    inputs = os.path.join(work, "inputs"); cbin = os.path.join(work, "c"); wasm = os.path.join(work, "vs-wasm")
    for d in (inputs, cbin, wasm): os.makedirs(d, exist_ok=True)
    head = subprocess.run(["git", "-C", tree, "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    builder_sha = sha(open(os.path.join(vs, "src/vs/kernel/wasm/valuescript.wasm"), "rb").read())
    core_sha = sha(open(os.path.join(vs, "src/vs/kernel/wasm/valuescript-core.wasm"), "rb").read())
    rec_path = os.path.join(out, f"{a.label}.jsonl")
    print(f"diag {a.label}: tree {head[:12]} builder {builder_sha[:16]} core {core_sha[:16]} -> {rec_path} ({et()})", flush=True)

    def cc(name, src):
        exe = os.path.join(cbin, name)
        if not os.path.exists(exe):
            libs = ["-lm", "-lpthread"] + (["-lpcre2-8"] if "regex-redux" in src else [])
            r = subprocess.run(["gcc", "-O3", "-I", os.path.dirname(src), "-o", exe, src] + libs, capture_output=True, text=True)
            if r.returncode: print(f"  C {name}: compile FAILED: {r.stderr[-300:]}"); return None
        return exe
    # inputs
    fasta_exe = cc("fasta", os.path.join(wl, "fasta/c/fasta.c"))
    def input_file(spec):
        if spec is None: return None
        kind, n = spec
        if kind == "fasta":
            f = os.path.join(inputs, f"fasta-{n}.txt")
            if not os.path.exists(f):
                with open(f, "wb") as fh: subprocess.run([fasta_exe, str(n)], stdout=fh, check=True)
            return f
        if kind == "file":
            f = os.path.join(inputs, n)
            if not os.path.exists(f): shutil.copy(os.path.join(wl, "kostya-brainfuck", n), f)
            return f
        if kind == "json":
            f = os.path.join(inputs, f"input-{n}.json")
            if not os.path.exists(f):
                g = cc("json-gen", os.path.join(wl, "json/gen.c"))   # writes input-<n>.json into its cwd; stdout = aggregates
                subprocess.run([g, str(n)], stdout=open(f + ".aggregates.txt", "wb"), check=True, cwd=inputs)
            return f
        if kind == "1brc":
            f = os.path.join(inputs, f"measurements-{n}.txt")
            if not os.path.exists(f):
                g = cc("1brc-gen", os.path.join(wl, "1brc/gen.c"))   # writes measurements-<n>.txt into its cwd
                subprocess.run([g, str(n)], stdout=subprocess.DEVNULL, check=True, cwd=inputs)
            return f
    load1 = lambda: os.getloadavg()[0]
    for row in a.rows.split(","):
        vsrc, csrc, args, inspec, oshape = ROWS[row]
        inp = input_file(inspec); base = os.path.basename(inp) if inp else None
        # oracle
        oracle = None
        if csrc:
            exe = cc(row, os.path.join(wl, csrc))
            if exe:
                if oshape == "argv": r = subprocess.run([exe] + args, capture_output=True, cwd=inputs)
                elif oshape == "stdin": r = subprocess.run([exe], stdin=open(inp, "rb"), capture_output=True, cwd=inputs)
                elif oshape == "file": r = subprocess.run([exe, base], capture_output=True, cwd=inputs)
                elif oshape == "1brc": r = subprocess.run([exe, base, "--workers", "1"], capture_output=True, cwd=inputs)
                if oshape == "1brc" and r.returncode == 0: r.stdout = r.stdout.split(b"\n")[0] + b"\n"   # cref appends a stations= line; the result line is the contract
                oracle = sha(r.stdout) if r.returncode == 0 else f"C-rc{r.returncode}"
        # compile the VS program with the tree's own toolchain
        w = os.path.join(wasm, f"{row}.wasm"); clog = os.path.join(wasm, f"{row}.compile.log"); cw = w[:-5] + ".cwasm"
        if not a.no_compile or not os.path.exists(w):
            t0 = time.monotonic()
            with open(clog, "w") as lg:
                r = subprocess.run(["node", os.path.join(vs, "bin/vs"), "compile", os.path.join(vs_src or wl, vsrc), "-o", w], stdout=lg, stderr=lg, cwd=tree)
                # S2: precompile the finished module (leg-independent — what `vs compile --aot` wires into the CLI leg)
                if a.aot and r.returncode == 0 and os.path.exists(w):
                    r = subprocess.run(["wasmtime", "compile", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", w, "-o", cw], stdout=lg, stderr=lg)
            csecs = time.monotonic() - t0
            if r.returncode or (not a.aot and not os.path.exists(w)) or (a.aot and not os.path.exists(cw)):
                rec = dict(row=row, label=a.label, tree=head, vehicle="rusage-maxrss/this-box", stage="compile", rc=r.returncode,
                           compile_s=round(csecs, 1), err=open(clog).read()[-400:], at=now())
                open(rec_path, "a").write(json.dumps(rec) + "\n"); print(f"  {row}: COMPILE FAILED rc={r.returncode} ({csecs:.0f}s) {rec['err'][-200:]!r}", flush=True); continue
        else: csecs = None
        vargs = ([base] if inp else []) + args
        cmd = WT_RUN + (["--dir", ".::/"] if inp else []) + [cw if a.aot else w, "--"] + vargs
        for rep in range(a.reps):
            l0 = load1()
            rc, wall, peak, outb, errt, term = run_measured(cmd, inputs, a.timeout)
            osha = sha(outb.split(b"\n")[0] + b"\n") if oshape == "1brc" else sha(outb)
            ok = (oracle is not None and osha == oracle) if oracle else (rc == 0)
            rec = dict(row=row, label=a.label, tree=head, builder_sha256=builder_sha, core_sha256=core_sha,
                       vehicle="rusage-maxrss/this-box", aot=a.aot, vs_src=vs_src, args=vargs, rep=rep, rc=rc, termination=term,
                       wall_s=round(wall, 3), peak_rss_bytes=peak, peak_rss_mib=round(peak / 2**20, 1),
                       stdout_sha256=osha, oracle_sha256=oracle, ok=ok, stdout_bytes=len(outb),
                       compile_s=round(csecs, 1) if csecs is not None else None, load1_before=round(l0, 2),
                       stderr_tail=errt if rc else "", at=now())
            open(rec_path, "a").write(json.dumps(rec) + "\n")
            print(f"  {row:19s} rep{rep} rc={rc:<3} {term:9s} peak={rec['peak_rss_mib']:8.1f} MiB wall={wall:7.2f}s ok={ok} ({et()})", flush=True)

if __name__ == "__main__": main()
