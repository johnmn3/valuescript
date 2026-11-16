#!/usr/bin/env python3
"""Threads subsystem test suite: the mesh leg (the L05 plan and the lanes
whose mesh tests are registered here: L03 a1-a13, L07 l07-*, L13 l13-* in async_futures.py).

Every threaded test runs the pipeline

  vs compile prog.vs -o prog.wasm          (also emits prog.names)
  python3 vs/wasm-threads/transform.py prog.wasm prog.names prog.threads.wasm
  <host> prog.threads.wasm --workers N [-- args...]

on ONE of the two mesh hosts (2026-10-12, verbatim: "We have a wasmtime host. And we have a node
host. For node, we can use JS. For wastime, we don't want to pay the rust build/confusion cost."):

  --host wasmtime (default)  python3 vs/term/hosts/wasmtime/vs-mesh   (the published `wasmtime` package, no Rust)
  --host node                node vs/wasm-threads/mesh.mjs

A test passes only when it passes on both; run the suite once per host. Both hosts are interpreted sources run from
the tree and every artifact is rebuilt per run, so there is no host binary that can be older than its source (the
Rust host this suite used to default to was a stale binary: audit, threads work, "the measured 4-worker crash").

Verdicts (C2): PASS, FAIL (an unexpected failure), XFAIL (fails as expected), XPASS (passes but was expected to
fail), CRASH (a mesh run trapped or the host failed: `vs-mesh: crash:` on stderr, rc 134, or a signal -- ALWAYS
unexpected, whatever the test expects: a crash is never an expected failure), TIMEOUT (a mesh run did not finish in
its bound -- always unexpected), INVALID (the harness could not set the test up, or refused to judge it, e.g. a
timing test on a loaded box). Exit 0 iff every verdict is PASS or XFAIL. `--self-test` runs five synthetic programs
and checks that the seven verdicts come out as they must.

Usage:
  python3 run.py [--host wasmtime|node] [--workdir DIR] [--only NAME ...] [--category C P M N A L]
                 [--no-perf] [--max-load X] [--self-test]
"""
import argparse
import json
import os
import re
import resource
import shutil
import statistics
import subprocess
import sys
import tempfile
import time

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(os.path.dirname(SCRIPT_DIR)))
VS_DIR = os.path.join(REPO, "vs")
WASM_THREADS = os.path.join(VS_DIR, "wasm-threads")
PROGS = os.path.join(SCRIPT_DIR, "progs")
VS_CLI = ["/bin/bash", os.path.join(VS_DIR, "scripts", "vs-wasm-leg"), "--cli"]
TRANSFORM = os.path.join(WASM_THREADS, "transform.py")
HOSTS = {
    "wasmtime": [sys.executable, os.path.join(VS_DIR, "term", "hosts", "wasmtime", "vs-mesh")],
    "node": ["node", os.path.join(WASM_THREADS, "mesh.mjs")],
}
CRASH_MARK = "vs-mesh: crash:"
ARTIFACT = os.environ.get("VALUESCRIPT_PATH") or os.path.join(VS_DIR, "src", "vs", "kernel", "wasm", "valuescript.wasm")


def fresh(out, deps):
    """out exists and is newer than every dep that exists"""
    if not os.path.exists(out):
        return False
    t = os.path.getmtime(out)
    return all(os.path.getmtime(d) <= t for d in deps if os.path.exists(d))

ENV = dict(os.environ)
# the transform refuses a program whose corpus inlined a mesh hook (FATAL, L05 M1); the harness transforms anyway and
# judges each row by the paths it `needs` (needs_check reads the transform's warning)
ENV["VS_MESH_ALLOW_INLINED_HOOKS"] = "1"

COMPILE_TIMEOUT = 300


class TestError(Exception):
    """the harness could not set the test up (a compile or transform failed, a program is missing): INVALID"""


class Invalid(Exception):
    """the test refuses to judge (e.g. a timing threshold on a loaded box): INVALID, with the reason; `numbers` keeps
    whatever the test measured before it refused, so the summary's perf block is not empty on a loaded box"""

    def __init__(self, why, numbers=None):
        super().__init__(why)
        self.numbers = dict(numbers or {})


def sh(cmd, timeout, cwd=None, stdin_text=None, env_extra=None):
    """Run cmd; return (rc, stdout, stderr, wall_seconds). Timeout -> rc None."""
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout,
                           cwd=cwd, env=dict(ENV, **env_extra) if env_extra else ENV,
                           input=stdin_text if stdin_text is not None else None)
        return p.returncode, p.stdout, p.stderr, time.time() - t0
    except subprocess.TimeoutExpired as e:
        out = e.stdout.decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        err = e.stderr.decode() if isinstance(e.stderr, bytes) else (e.stderr or "")
        return None, out, err, time.time() - t0


class Fixture:
    """F1 pipeline + caches. One compile+transform per program per run."""

    def __init__(self, workdir, host):
        self.workdir = workdir
        self.host = host
        self.host_cmd = HOSTS[host]
        self.runs = []         # this test's mesh runs: (rc, crashed, timed_out, tail)
        self._compiled = {}    # prog_name -> (wasm, names)
        self._transformed = {}  # prog_name -> threads_wasm
        self.xf_log = {}       # prog_name -> the transform's stderr (what it rewired, the setters it found real)
        os.makedirs(workdir, exist_ok=True)

    def compile(self, prog_name, src_path=None):
        """vs compile progs/<prog_name>.vs -> workdir/<prog_name>.wasm (+ .names)."""
        if prog_name in self._compiled:
            return self._compiled[prog_name]
        src = src_path or os.path.join(PROGS, prog_name + ".vs")
        if not os.path.exists(src):
            raise TestError(f"program not found: {src}")
        out = os.path.join(self.workdir, prog_name + ".wasm")
        names = os.path.splitext(out)[0] + ".names"
        if fresh(out, [src, ARTIFACT]) and os.path.exists(names):
            # --workdir reused across runs (one per host): an artifact newer than its source and the builder is kept
            self._compiled[prog_name] = (out, names)
            return out, names
        rc, so, se, wall = sh(VS_CLI + ["compile", src, "-o", out],
                              COMPILE_TIMEOUT)
        if rc != 0 or not os.path.exists(out):
            raise TestError(f"vs compile {prog_name} failed rc={rc}: {se[-2000:]}")
        names = os.path.splitext(out)[0] + ".names"
        if not os.path.exists(names):
            raise TestError(f"vs compile {prog_name}: no .names file at {names}")
        self._compiled[prog_name] = (out, names)
        return out, names

    def transform(self, prog_name, src_path=None):
        """transform.py -> workdir/<prog_name>.threads.wasm (+ .tcb.json)."""
        if prog_name in self._transformed:
            return self._transformed[prog_name]
        wasm, names = self.compile(prog_name, src_path)
        out = os.path.join(self.workdir, prog_name + ".threads.wasm")
        rc, so, se, wall = sh(
            [sys.executable, TRANSFORM, wasm, names, out], 120)
        self.xf_log[prog_name] = se
        if rc != 0 or not os.path.exists(out):
            raise TestError(f"transform.py {prog_name} failed rc={rc}: {se[-2000:]}")
        if not os.path.exists(out + ".tcb.json"):
            raise TestError(f"transform.py {prog_name}: no .tcb.json sidecar")
        self._transformed[prog_name] = out
        return out

    def run_mesh(self, threads_wasm, workers, args=(), timeout=120, flags=(), env_extra=None):
        """Run on the chosen mesh host. Returns (rc, stdout, stderr, wall); rc None on a timeout. Every run is
        recorded: a run that timed out makes the test TIMEOUT, one that crashed makes it CRASH (C2)."""
        cmd = self.host_cmd + [threads_wasm, "--workers", str(workers)] + list(flags)
        if args:
            cmd += ["--"] + list(args)
        rc, so, se, wall = sh(cmd, timeout, cwd=self.workdir, env_extra=env_extra)
        crashed = rc is not None and (CRASH_MARK in se or rc == 134 or rc < 0)
        self.runs.append((rc, crashed, rc is None, (se.strip().splitlines() or [""])[-1][:200]))
        return rc, so, se, wall

    def run_serial(self, wasm, args=(), timeout=120):
        """Run the UNTRANSFORMED module under plain wasmtime (F2 serial ref).

        NOTE: program args are passed WITHOUT `--`: this wasmtime/VS-runtime
        combination leaks a literal "--" into *command-line-args* when the
        separator is used."""
        cmd = ["wasmtime", "run", "-W", "exceptions=y", "-W", "shared-memory=y",
               wasm]
        if args:
            cmd += list(args)
        return sh(cmd, timeout, cwd=self.workdir)

    def run_serial_host(self, wasm, args=(), timeout=300, stats=False):
        """The serial reference ON THIS RUN'S HOST: the untransformed module on one thread -- plain `wasmtime run` (as
        run_serial, with / preopened) under --host wasmtime, `node mesh.mjs <module> --serial` under --host node. Returns (rc, stdout,
        stderr, wall, cpu): cpu = the child process's user + system seconds (getrusage of the reaped child)."""
        if self.host == "wasmtime":
            # the file system as the mesh hosts see it (mesh.mjs and vs-mesh preopen /): a program reads its input
            cmd = ["wasmtime", "run", "-W", "exceptions=y", "-W", "shared-memory=y", "--dir", "/", wasm] + list(args)
        else:
            cmd = HOSTS["node"] + [wasm, "--serial"] + (["--"] + list(args) if args else [])
        r0 = resource.getrusage(resource.RUSAGE_CHILDREN)
        rc, so, se, wall = sh(cmd, timeout, cwd=self.workdir, env_extra={"VS_MESH_STATS": "1"} if stats else None)
        r1 = resource.getrusage(resource.RUSAGE_CHILDREN)
        cpu = (r1.ru_utime - r0.ru_utime) + (r1.ru_stime - r0.ru_stime)
        return rc, so, se, wall, cpu

    def exports(self, wasm_path):
        """F4: export name set via wasm-objdump."""
        rc, so, se, _ = sh(["wasm-objdump", "-x", wasm_path], 60)
        if rc != 0:
            raise TestError(f"wasm-objdump -x failed: {se[-500:]}")
        in_exports = False
        names = set()
        for line in so.splitlines():
            if line.startswith("Export["):
                in_exports = True
                continue
            if in_exports:
                if line and not line.startswith(" "):
                    break
                m = re.search(r'-> "(.*)"', line)
                if m:
                    names.add(m.group(1))
        return names

    def func_index(self, prog_name, dotted_name):
        """Look up a func index by dotted name in the .names file."""
        _, names = self.compile(prog_name)
        with open(names) as f:
            for line in f:
                parts = line.strip().split("\t")
                if len(parts) >= 2 and parts[1] == dotted_name:
                    return int(parts[0])
        raise TestError(f"{dotted_name} not in {names}")

    def wat_of(self, wasm_path, tag):
        """wasm2wat (with names where present) for static inspection."""
        out = os.path.join(self.workdir, tag + ".wat")
        rc, so, se, _ = sh(["wasm2wat", "--enable-threads",
                            "--enable-exceptions", wasm_path, "-o", out], 120)
        if rc != 0:
            raise TestError(f"wasm2wat failed: {se[-500:]}")
        with open(out) as f:
            return f.read()

    @staticmethod
    def median3(fn):
        vals = [fn() for _ in range(3)]
        return statistics.median(vals), vals


# --------------------------------------------------------------------------
# result container + registry
# --------------------------------------------------------------------------
class Result:
    def __init__(self, name, category, expect, ok, detail, numbers=None):
        self.name = name
        self.category = category      # C, P, M, N
        self.expect = expect          # "pass" | "fail"
        self.ok = ok
        self.detail = detail
        self.numbers = numbers or {}

    @property
    def verdict(self):
        if getattr(self, "_verdict_override", None):
            return self._verdict_override
        if self.ok and self.expect == "pass":
            return "PASS"
        if not self.ok and self.expect == "fail":
            return "XFAIL"
        if self.ok and self.expect == "fail":
            return "XPASS"
        return "FAIL"


TESTS = []


def test(name, category, expect):
    def deco(fn):
        TESTS.append((name, category, expect, fn))
        return fn
    return deco


def _last(pat, text):
    """Last regex match group(1). Worker init replays execute the program's
    top-level forms BEFORE main's _start, so their printlns come first; the
    LAST printed line is main's real run."""
    ms = list(re.finditer(pat, text))
    return ms[-1].group(1) if ms else None

# --------------------------------------------------------------------------
# 2. L05 threads-workers: the constraint tests (the L05 plan C1-C17)
# --------------------------------------------------------------------------
# One row per program: the constraint it carries, the program (progs/<prog>.vs), the worker count, the line it prints,
# the Clojure/VSv1 answer, and `expect` -- "pass" for every contract whose producer is in this tree; "fail" (XFAIL)
# only where the row names the OTHER work whose producer the builder lacks. A row's `needs` names what the BUILDER
# (the committed valuescript.wasm, or VALUESCRIPT_PATH) must carry for the program to reach the mesh at all; the
# harness reads it from the transform's own log and answers INVALID with the reason when it is missing, instead of
# running a program that cannot reach the mesh:
#   core-hooks  the builder's core.vs CALLS its mesh hooks (L05: core.vs defines prog-h-vfuture-slot-* and the other
#               hooks after every caller; a builder whose core inlined them -- the transform's "warning: inlined mesh
#               hooks" names a vs.core future hook; without VS_MESH_ALLOW_INLINED_HOOKS=1 the transform refuses it --
#               spins a mesh deref allocating until out of memory)
#   par-hooks   the builder's core.vs CALLS the auto-parallel engine's prims (prog-h-future-spawn / -join / worker?):
#               the transform's inlined-hooks warning names none of them and its rewire of prog-h-future-spawn finds a
#               call site, so pmap's chunks can reach a worker
#   setters     the program link exports REAL thread-id setters (L05 C8, boot.vs lk_live roots lk_host_roots in a
#               program link; the transform logs `real: [...]` naming all four)
# The legacy rows of the first threads plan (c1-c7, n1-n3b, m1-m7, docs/test-plans/threads-test-plan.md) are carried
# here under their constraint: c1-c3 (the setter exports exist) -> l05-c8-setters-real; c4 -> l05-c8-owner-guard-c4
# (+ its same-thread control); c5 -> l05-c3-init-once-c5; c6 -> l05-c3-globals-image-c6; c7 -> l05-c6-def-slot0-c7;
# n1 -> l05-c6-2arity-n1; n2 (the worker loop's hardcoded id 0) -> l05-c11-pool-api's `workers= [1 2]` and
# l05-c8-worker-id-m4 (each worker's own id, read from the program); n3 -> l05-c3-adopt-sees-main-def-n3 (its
# behaviour half; the static half read vs_worker_init, which C3 deleted with the replay); n3b (the replay extractor's
# silent empty init) -> deleted with the extractor, its contract ("worker init never silently empty") carried by
# l05-c3-init-once and l05-c3-init-throw-loud; m1-m3 -> l05-c11-*-m1/m2/m3 (the pool API resolves and runs, serial
# leg); m4 -> l05-c8-worker-id-m4; m5 -> l05-c6-deref-blocks-m5; m6 -> l05-m6-closure-shapes; m7 ->
# l05-c1-least-loaded-m7.

XF_RE_INLINED = re.compile(r"warning: inlined mesh hooks .*vs\.core/prog-h-(vfuture-slot|mesh-active|mesh-spawn|mesh-yield|signal)")
XF_RE_REAL = re.compile(r"real: \[([^\]]*)\]")
XF_RE_INLINED_PAR = re.compile(r"warning: inlined mesh hooks .*vs\.core/prog-h-(future-spawn|future-join|worker\?)"
                               r"|rewired vs\.core/prog-h-future-spawn \(func \d+\) -- note: no call site")


def needs_check(fx, prog, needs):
    """None when the builder carries what `needs` names, else the INVALID reason (read from the transform's log)."""
    if not needs:
        return None
    log = fx.xf_log.get(prog, "")
    for n in needs:
        if n == "core-hooks":
            if XF_RE_INLINED.search(log):
                return ("the builder's core.vs inlines its mesh hooks into their callers (transform: 'warning: inlined "
                        "mesh hooks' names a vs.core future hook): a mesh deref / yield cannot reach the mesh -- needs a "
                        "builder carrying L05's core.vs (38495d2: the hooks defined after their callers)")
        elif n == "par-hooks":
            if XF_RE_INLINED_PAR.search(log):
                return ("the auto-parallel engine's spawn is not a call in this program (transform: 'rewired "
                        "vs.core/prog-h-future-spawn ... note: no call site', or the inlined-hooks warning names an engine "
                        "prim): the builder's core.vs inlined it into pmap's body, so pmap cannot reach a worker -- needs "
                        "a builder carrying L05's core.vs (the hooks defined after their callers)")
        elif n == "setters":
            m = XF_RE_REAL.search(log)
            real = [x.strip().strip("'") for x in m.group(1).split(",")] if m else []
            if len([x for x in real if x]) != len(SETTER_EXPORTS):
                return (f"the program link exports {len([x for x in real if x])} real thread-id setter(s) of "
                        f"{len(SETTER_EXPORTS)} ({real}): the others are the link's `unreachable` stubs -- needs a "
                        f"builder carrying L05's boot.vs (lk_live roots the host setters in a program link)")
    return None


SETTER_EXPORTS = ["vec_set_current_thread_id", "vec_transient_set_current_thread_id",
                  "sarr_set_current_thread_id", "alloc_set_current_thread_id"]


def mesh_line(fx, prog, workers, pat, timeout=120, args=(), needs=()):
    """transform + run once on the mesh; (rc, the LAST capture of pat, wall, stdout+stderr tail)"""
    tw = fx.transform(prog)
    why = needs_check(fx, prog, needs)
    if why:
        raise Invalid(why)
    rc, so, se, wall = fx.run_mesh(tw, workers, args=args, timeout=timeout)
    got = _last(pat, so)
    return rc, got, wall, so, se


def want_line(prog, workers, pat, expected, what, needs=(), timeout=120):
    def run(fx):
        rc, got, wall, so, se = mesh_line(fx, prog, workers, pat, timeout=timeout, needs=needs)
        ok = rc == 0 and got is not None and got.strip() == expected
        detail = f"{what}: printed {got!r} (rc={rc}, wall={wall:.1f}s); expected {expected!r}"
        if not ok:
            detail += f" -- tail: {(so[-200:] + ' | ' + se[-300:])!r}"
        return (ok, detail, {"printed": got})
    return run


# name, constraint, program, workers, pattern, expected, what, expect, needs
L05_ROWS = [
    ("l05-c3-init-once", "C3", "init_once", 3, r"sum=\s*(.*)$", "21 counter= 1",
     "a top-level side effect runs once with --workers 3 (no _start replay); six futures read the atom", "pass", ()),
    ("l05-c3-init-once-c5", "C3", "c5_init_echo", 3, r"join=\s*(\S+)", "1",
     "c5: the program's join answers 1 (INIT-RAN counted by the row's own check)", "pass", ()),
    ("l05-c3-globals-image-c6", "C3", "c6_def_divergence", 2, r"worker-answer-2=\s*(\S+)", "42",
     "c6: a worker reads main's top-level def (the adopted globals image)", "pass", ()),
    ("l05-c3-adopt-sees-main-def-n3", "C3", "n3_empty_init", 1, r"worker-greeting=\s*(\S+)", "hello",
     "n3: a worker's view of a top-level def equals main's", "pass", ()),
    ("l05-c5-join-throw", "C5", "join_throw", 1, r"join=\s*(\S+)", "boom",
     "a thrown worker task rethrows its own exception at the joiner, at one worker", "pass", ()),
    ("l05-c6-def-slot0-c7", "C6", "c7_def_slot0", 1, r"joined=\s*(\S+)", "41",
     "c7: the first future (slot 0), def-held, joins to 41", "pass", ()),
    ("l05-c6-deref-blocks-m5", "C6", "m5_future_deref", 2, r"v=\s*(\S+)", ":done",
     "m5: @ on a mesh future blocks for the worker's value", "pass", ("core-hooks",)),
    ("l05-c7-bindings-conveyed", "C7", "bindings", 2, r"conv=\s*(\S+)", "2",
     "a future made inside (binding [*x* 2]) reads 2 on its worker (conveyance)", "pass", ()),
    ("l05-c7-bindings-own", "C7", "bindings", 2, r"own=\s*(\[.*\])", "[3 4]",
     "two futures on two workers each bind *x* and read their own value (per-thread binding)", "pass", ()),
    ("l05-c7-bindings-isolated", "C7", "bindings", 2, r"iso=\s*(\S+)", "1",
     "a worker that binds nothing reads the root while another worker's binding is in force", "pass", ()),
    ("l05-c7-bindings-root", "C7", "bindings", 2, r"root=\s*(\S+)", "1",
     "main's root is untouched", "pass", ()),
    # round 3 MF3: the auto-parallel engine's spawns convey the bindings (core.vs prog-h-convey at each spawn); each line
    # is the distinct [value on-a-worker?] pairs the body saw, so a body that ran on main cannot pass
    ("l05-mf3-pmap-conveyed", "C7", "pmap_bindings", 2, r"pmap=\s*(\[.*\])", "[[2 true]]",
     "pmap's body on a worker reads the binding in force where pmap was called (one chunk)", "pass", ("par-hooks",)),
    ("l05-mf3-pmap-chunks-conveyed", "C7", "pmap_bindings", 2, r"pmap-chunks=\s*(\[.*\])", "[[3 true]]",
     "pmap over three 1024-chunks, each spawned lazily inside the binding, reads it on the workers", "pass",
     ("par-hooks",)),
    ("l05-mf3-pmap-sync-conveyed", "C7", "pmap_bindings", 2, r"pmap-sync=\s*(\[.*\])", "[[4 true]]",
     "pmap-sync (thread-pmap-chunks / prog-h-par-dispatch, three chunks) reads the binding on the workers", "pass",
     ("par-hooks",)),
    ("l05-mf3-pmap-root", "C7", "pmap_bindings", 2, r"root=\s*(\S+)", "1",
     "main's root is untouched after the conveyed pmaps", "pass", ("par-hooks",)),
    ("l05-c8-worker-id-m4", "C8", "m4_worker_id", 2, r"worker-sees=\s*(\S+)", "true",
     "m4: thread-worker? is true on a worker (each instance's own id)", "pass", ()),
    ("l05-c8-owner-guard-c4-same-control", "C8", "c4_same_thread", 2, r"same-count=\s*(\S+)", "4",
     "c4 control: a transient conj!-ed on the thread that made it succeeds", "pass", ()),
    ("l05-c9-in-pool", "C9", "in_targets", 2, r"pool=\s*(\S+)", "3",
     "@(in :pool (+ 1 2)) is 3 on a worker (L13 C13's thread-dispatch: the committed builder trips `keyword?`)",
     "fail", ("core-hooks",)),
    ("l05-c9-in-named-worker", "C9", "in_targets", 2, r"same=\s*(\S+)", "true",
     "a named worker handle routes two `in` calls to the same worker (L13 C14)", "fail", ("core-hooks",)),
    ("l05-c10-yield-spawn", "C10", "yield", 2, r"y1=\s*(\S+)", "42",
     "@(spawn (yield (+ 40 2))) is 42", "pass", ("core-hooks",)),
    ("l05-c10-yield-first-wins", "C10", "yield", 2, r"y2=\s*(\S+)", "1",
     "@(future (yield 1) (yield 2) 3) is 1", "pass", ("core-hooks",)),
    ("l05-c10-yield-nested", "C10", "yield", 2, r"y3=\s*(\S+)", "5",
     "a nested future's yield settles the inner future: @(future @(future (yield 5))) is 5", "pass", ("core-hooks",)),
    ("l05-c10-yield-none", "C10", "yield", 2, r"y0=\s*(\S+)", "3",
     "a body that never yields joins its own value", "pass", ("core-hooks",)),
    ("l05-c10-yield-main", "C10", "yield", 2, r"y4=\s*(\S+)", "7",
     "(yield 7) on main answers 7", "pass", ("core-hooks",)),
    ("l05-c10-yield-timer", "C10", "yield_timer", 2, r"y-timer=\s*(\S+)", "99",
     "a timer callback's yield settles the spawn (L15 G6: timers on the mesh)", "fail", ("core-hooks",)),
    ("l05-c11-pool-api-procs", "C11", "pool_api", 2, r"procs=\s*(\S+)", "2",
     "(available-processors) is the --workers count", "pass", ()),
    ("l05-c11-pool-api-pcalls", "C11", "pool_api", 2, r"pcalls=\s*(\[.*\])", "[1 2]",
     "(thread-pcalls f g) is [(f) (g)]", "pass", ()),
    ("l05-c11-pool-api-workers", "C11", "pool_api", 2, r"workers=\s*(\[.*\])", "[1 2]",
     "thread-pcalls runs both calls on workers, ids 1 and 2", "pass", ()),
    ("l05-c11-pool-api-shutdown", "C11", "pool_api", 2, r"after=\s*(\S+)", ":rejected",
     "a spawn after (thread-shutdown) throws RejectedExecutionException", "pass", ()),
    ("l05-c16-tap-relay", "C16", "tap_relay", 4, r"taps=\s*(\[.*\])", "[1 2 3 4]",
     "four workers' tap> reach main's tap within 1 s", "pass", ("core-hooks",)),
    # box-cache publication race (2026-10-13): four workers first-touch and churn the shared
    # lazily-published caches ($bcache/$bdm/$vrc/$fnval, the intern roots) at once; every worker
    # verifies its arms internally and all four checksums must equal the serial golden value.
    # Unfixed: RUN-TRIP ClassCastException (Object read as Number) ~2/14 runs.
    ("fix-boxcache-publication-stress", "C17", "boxcache_race_stress", 4, r"stress=\s*(.*)$", "PASS 3954626416",
     "4 workers race first-use boxing/interning on the shared box caches; checksums = serial golden", "pass", ()),
    # c-speed U2.2 LV (L-CORE pair 1): four workers nth ONE split-lines view concurrently,
    # each over its own band; the view's cache entry is claimed/published by CAS in core.vs,
    # so every worker must read the ONE cached string per line, identical? to main's reads.
    # Marked for the pair/mesh run: needs the pair-1 builder (L-CORE core.vs; seq answers
    # ride L-SEQPORT's seqkind 5) -- a serial vs test cannot carry this row.
    ("u22-lv-concurrent-nth", "C18", "u22_lv_concurrent_nth", 4, r"lv=\s*(\S+)", "PASS",
     "4 workers nth one split-lines view concurrently; all reads identical? to main's", "pass", ()),
    # D54 (2026-11-10): concurrent var CREATION with heap values. vars.vs vr_intern's lost registry CAS released the
    # value once more than it held it, so a loser's value was installed under-counted and freed under its Var. MEASURED
    # on pair ef1da003 before the fix: 3/3 runs bad (a ClassCastException; 2,263 and 2,252 of 2,400); with the release
    # removed (the compiled module patched), 3/3 `vals-ok= 2400 missing= 0`, tally unheld 0.
    ("d54-var-intern-race", "C13", "var_intern_race", 4, r"vals-ok=\s*(.*)$", "2400 missing= 0",
     "4 workers intern 600 vars each holding fresh strings while the others do; after a churn every value reads back", "pass", ()),
]
for _name, _c, _prog, _w, _pat, _exp, _what, _expect, _needs in L05_ROWS:
    test(_name, "C", _expect)(want_line(_prog, _w, _pat, _exp, f"{_c} {_what}", needs=_needs))


# U2.2 F5-MESH (L-PSCR, the wave-3 mesh leg; u2.2-plan PLAN.md SS1 L-PSCR +
# cspeed PLAN.md SS2.D): tables under the mesh. The program opens a
# vs.ThreadUnsafePscr table per task on the task's own thread -- the rows are
# prog: exports of program_runtime.vs (F5p), so this row judges only on a pair
# whose link carried them (the collated U2.2 pair; the finisher's pair-3 leg).
# Claimed regions stay flat because close! restores TOP and the next open!
# bumps the same run again: one claim per worker thread, ever, at this size.
F5_MESH_ROWS = [
    ("f5-mesh-pscr-flat", "F5", "f5_pscr_mesh", 4, r"tasks=\s*(.*)$", "200 maxregions= 1 bad= 0",
     "200 tasks (4 workers x 50) each open a PSCR table, add through the fused row with a nested-future payload, promote, close; every thread's claimed-region count still 1", "pass", ()),
]
for _name, _c, _prog, _w, _pat, _exp, _what, _expect, _needs in F5_MESH_ROWS:
    test(_name, "C", _expect)(want_line(_prog, _w, _pat, _exp, f"{_c} {_what}", needs=_needs))


@test("l05-c6-handle-def", "C", "pass")
def t_l05_c6_handle_def(fx):
    """C6 (T5, round 3 MF2): a def-held future handle derefs and joins: handle_def.vs prints `deref= 42` FIRST -- the
    blocking `@` on the handle (core.vs prog-h-vfuture-deref-slot), not a cell an earlier join filled -- and then
    `joined= 42`, in that order. BOTH lines are read: the row exists to read the `@` path (round 2 read `joined=` only, so a wrong
    `@` with a right join passed)."""
    tw = fx.transform("handle_def")
    why = needs_check(fx, "handle_def", ("core-hooks",))
    if why:
        raise Invalid(why)
    rc, so, se, wall = fx.run_mesh(tw, 2)
    d, j = _last(r"deref=\s*(\S+)", so), _last(r"joined=\s*(\S+)", so)
    di, ji = so.rfind("deref="), so.rfind("joined=")
    in_order = 0 <= di < ji            # the blocking @ answered first: deref= prints before joined=
    ok = rc == 0 and d == "42" and j == "42" and in_order
    detail = (f"C6 deref= {d!r} joined= {j!r} (rc={rc}, wall={wall:.1f}s); expected '42' and '42', deref= printed "
              f"before joined= ({'yes' if in_order else 'NO'})")
    return (ok, detail if ok else detail + f" -- tail: {(so[-200:] + ' | ' + se[-300:])!r}", {})


C17_ROWS = 500000                   # the plan's input size (C17: 500k rows)
C17_LIMITS = {1: 1.30, 2: 0.70, 4: 0.45}   # the plan's thresholds: N workers <= limit x serial (C1: 1 worker within 1.30x)
C17_REPS = 3


def _mesh_stats(se):
    """the VS_MESH_STATS line both hosts print at exit: {thread id: cpu seconds}, or None"""
    m = re.search(r"stats host=\S+(?: serial)? wall_ms=\d+ .*", se)
    if not m:
        return None
    return {int(a): int(b) / 1000.0 for a, b in re.findall(r"cpu_ms\[(\d+)\]=(\d+)", m.group(0))}


@test("l05-c17-brc-scaling", "P", "pass")
def t_l05_c17_scaling(fx):
    """C17 (round 3 MF1, the plan's p-series row): vs/bench/1brc/bench_parallel_wasm.vs over 500,000 generated rows,
    the medians of 3 runs each of serial (THIS host's serial reference: `wasmtime run`, or `node mesh.mjs --serial`, the
    file in 1 chunk), 1, 2 and 4 workers (the file in N chunks). Every run must print the serial run's answer. Two
    ratios per N, both judged against the plan's limits (1 worker <= 1.30 -- C1's perf leg, 2 workers <= 0.70,
    4 workers <= 0.45):
      wall  = the N-worker run's wall / the serial wall (the plan's test);
      cpu   = the CPU critical path (main's CPU + the slowest worker's, from the VS_MESH_STATS line) / the serial CPU,
              the serial CPU being the SMALLER of the serial process's CPU (getrusage) and the 1-worker run's main +
              worker thread CPU -- the stricter denominator. The work splits only if this one holds; the wall follows
              it only on a box with N free cores.
    MEASURED 2026-10-13 (L05 round 2, load 5.5-10): wall 0.86x / 0.88x (wasmtime), 0.89x / 1.03x (node); cpu 0.49x /
    0.31x (wasmtime), 0.66x / 0.41x (node). A timing test: INVALID when the 1-minute load, sampled before and after the
    measurement, exceeds --max-load -- every number is still in the reason, stamped with the load (L17's quiet-box
    rerun is the verdict). A wrong answer, a non-zero exit or a RUN-TRIP is not a timing matter: it is FAIL on any
    box, judged BEFORE the load (round 3 M3); only a threshold shortfall is INVALID under load, and INVALID keeps
    every number in its Result."""
    load0 = load_1min()
    src = os.path.join(SCRIPT_DIR, "..", "..", "bench", "1brc", "bench_parallel_wasm.vs")
    data = os.path.join(fx.workdir, "brc_500k.txt")
    if not os.path.exists(data):
        _gen_brc_data(data, nlines=C17_ROWS)
    wasm, _ = fx.compile("bench_parallel_wasm", src_path=src)
    tw = fx.transform("bench_parallel_wasm", src_path=src)
    answer = lambda so: [ln for ln in so.splitlines() if ln.startswith("{") or ln.startswith("stations=")]
    ser = []
    for _ in range(C17_REPS):
        rc, so, se, wall, cpu = fx.run_serial_host(wasm, args=(data, "1"), timeout=600)
        if rc != 0 or len(answer(so)) != 2:
            return (False, f"the serial reference failed rc={rc} {se.strip()[-200:]!r}", {})
        ser.append((wall, cpu, answer(so)))
    ref = ser[0][2]
    walls, cps, w1cpu, bad = {}, {}, [], []
    for n in (1, 2, 4):
        ws, cs = [], []
        for i in range(C17_REPS):
            rc, so, se, wall = fx.run_mesh(tw, n, args=(data, str(n)), timeout=600, env_extra={"VS_MESH_STATS": "1"})
            st = _mesh_stats(se)
            if rc != 0 or answer(so) != ref or not st:
                trip = re.search(r"RUN-TRIP.*", se)
                bad.append(f"{n}w run {i + 1}: rc={rc} answer={'same' if answer(so) == ref else 'DIFFERS'} "
                           f"stats={'yes' if st else 'NO'} {trip.group(0)[:120] if trip else se.strip()[-120:]!r}")
                continue
            workers = [v for k, v in st.items() if k > 0]
            ws.append(wall)
            cs.append(st.get(0, 0.0) + (max(workers) if workers else 0.0))
            if n == 1:
                w1cpu.append(sum(st.values()))
        if ws:
            walls[n], cps[n] = statistics.median(ws), statistics.median(cs)
    s_wall = statistics.median([w for w, _, _ in ser])
    s_cpu_proc = statistics.median([c for _, c, _ in ser])
    s_cpu = min(s_cpu_proc, statistics.median(w1cpu)) if w1cpu else s_cpu_proc
    load1 = load_1min()
    nums = {"serial_wall_s": round(s_wall, 2), "serial_cpu_s": round(s_cpu, 2), "serial_proc_cpu_s": round(s_cpu_proc, 2),
            "load_before": load0, "load_after": load1}
    parts = [f"serial wall {s_wall:.2f}s cpu {s_cpu:.2f}s (process {s_cpu_proc:.2f}s"
             + (f", 1w threads {statistics.median(w1cpu):.2f}s)" if w1cpu else ")")]
    ok = not bad
    for n in (1, 2, 4):
        if n not in walls:
            ok = False
            continue
        rw, rc_ = walls[n] / s_wall, cps[n] / s_cpu
        nums.update({f"w{n}_wall_s": round(walls[n], 2), f"w{n}_wall_x": round(rw, 2), f"w{n}_cpu_path_x": round(rc_, 2)})
        lim = C17_LIMITS.get(n)
        if lim is not None:
            ok = ok and rw <= lim and rc_ <= lim
        parts.append(f"{n}w wall {walls[n]:.2f}s = {rw:.2f}x, cpu path {cps[n]:.2f}s = {rc_:.2f}x"
                     + (f" (limit {lim:.2f}x: wall {'met' if rw <= lim else 'NOT met'}, cpu "
                        f"{'met' if rc_ <= lim else 'NOT met'})" if lim is not None else ""))
    detail = "; ".join(parts) + (f"; FAILED RUNS: {'; '.join(bad)}" if bad else "")
    if bad:
        return (False, detail + f" (load {load0} / {load1})", nums)
    worst = max(x for x in (load0, load1) if x is not None) if (load0 is not None or load1 is not None) else None
    if worst is not None and worst > fx.max_load:
        raise Invalid(f"1-minute load {load0} before / {load1} after > {fx.max_load}: the thresholds are not judged on "
                      f"a loaded box; measured: {detail}", nums)
    return (ok, detail + f" (load {load0} / {load1})", nums)


@test("l05-c1-pickup-latency", "C", "pass")
def t_l05_c1(fx):
    """C1: a posted task starts within one wake, not one ring revolution: the median round trip of one task posted to
    an idle worker 100 times (submit, pickup, run, join; an upper bound of submit-to-start) is <= 5000 us, at 1, 2 and
    4 workers. A timing test: INVALID above --max-load."""
    load = load_1min()
    if load is not None and load > fx.max_load:
        raise Invalid(f"1-minute load {load:.2f} > {fx.max_load}: a timing threshold is not judged on a loaded box")
    meds = {}
    for w in (1, 2, 4):
        rc, got, wall, so, se = mesh_line(fx, "pickup_latency", w, r"pickup-us=\s*(\d+)")
        if rc != 0 or got is None:
            return (False, f"pickup_latency at {w} worker(s) failed (rc={rc}): {se[-300:]!r}", {})
        meds[w] = int(got)
    ok = all(v <= 5000 for v in meds.values())
    return (ok, f"median round trip (us) by workers {meds}; threshold 5000 us", {f"w{w}_us": v for w, v in meds.items()})


@test("l05-c1-least-loaded-m7", "C", "pass")
def t_l05_m7(fx):
    """C1 (m7): 8 futures on 4 workers, two of them 2 s and the rest fast: a task never queues behind a busy worker
    while another is idle, so the run takes ~2 s, not 4 s. A timing test: INVALID above --max-load."""
    load = load_1min()
    if load is not None and load > fx.max_load:
        raise Invalid(f"1-minute load {load:.2f} > {fx.max_load}: a timing threshold is not judged on a loaded box")
    rc, got, wall, so, se = mesh_line(fx, "m7_imbalance", 4, r"total-ms=\s*([\d.]+)")
    dt = float(got) if got else -1
    return (rc == 0 and 0 < dt < 3000, f"total-ms={dt:.0f} (rc={rc}); bound 3000 ms", {"total_ms": dt})


@test("l05-c3-init-throw-loud", "C", "pass")
def t_l05_init_throw(fx):
    """C3 (T3): a throw in a top-level form fails the run where it threw, non-zero, inside 10 s, the error named, and
    nothing after it runs -- never a hang (before: rc 124, the replayed throw escaped worker init)."""
    tw = fx.transform("init_throw")
    rc, so, se, wall = fx.run_mesh(tw, 2, timeout=30)
    named = "init-boom" in (so + se)
    ok = rc not in (None, 0) and wall < 10 and named and "after" not in so and "before" in so
    return (ok, f"rc={rc} wall={wall:.1f}s error named={named} stdout={so.strip()!r}", {})


@test("l05-c3-init-once-count", "C", "pass")
def t_l05_init_count(fx):
    """C3 (T2, c5's shape): INIT-RAN prints exactly once with --workers 3 (before: 1 + N, every worker replayed
    _start)."""
    for prog in ("init_once", "c5_init_echo"):
        tw = fx.transform(prog)
        rc, so, se, wall = fx.run_mesh(tw, 3, timeout=60)
        n = so.count("INIT-RAN")
        if not (rc == 0 and n == 1):
            return (False, f"{prog}: INIT-RAN printed {n}x with --workers 3 (rc={rc})", {})
    return (True, "INIT-RAN once in init_once and c5_init_echo at --workers 3", {})


@test("l05-c4-p6-slots-under-2s", "C", "pass")
def t_l05_c4(fx):
    """C4: the replay-unsafe p6_slots.vs ((reduce + results) over 800 joins) runs once, on main, and completes: 800
    in-flight futures at 2 and 4 workers, checksum 0+...+799 = 319600, each run under 2 s (measured with the replay-safe
    variant before: 0.53 / 0.61 s; under the replay it hung at the init barrier)."""
    walls = {}
    for w in (2, 4):
        rc, got, wall, so, se = mesh_line(fx, "p6_slots", w, r"checksum=\s*(\d+)", timeout=60)
        if rc != 0 or got != "319600":
            return (False, f"{w} workers: rc={rc} checksum={got} wall={wall:.1f}s {se[-300:]!r}", {})
        walls[w] = round(wall, 2)
    return (all(v < 2.0 for v in walls.values()), f"walls (s) by workers {walls}; bound 2 s each",
            {f"w{w}_s": v for w, v in walls.items()})


@test("l05-c8-setters-real", "C", "pass")
def t_l05_setters(fx):
    """C8 (T7, the legacy c1-c3): the program link exports the four thread-id setters, every one a real function (the
    sidecar's `setters` names all four), so a host stamps each instance's ids. Before: three of the four were the
    link's `unreachable` stubs (the program's walk never reached what nothing in it calls)."""
    tw = fx.transform("owner_guards")
    with open(tw + ".tcb.json") as f:
        setters = json.load(f).get("setters", [])
    ok = sorted(setters) == sorted(SETTER_EXPORTS)
    return (ok, f"sidecar setters={setters}; expected all four {SETTER_EXPORTS}", {"setters": len(setters)})


@test("l05-c8-owner-guard", "C", "pass")
def t_l05_owner(fx):
    """C8 (T7): a transient made on worker 1 and conj!-ed on worker 2 throws the owner-guard error: the run never prints
    `cross-count= 4` (a silent cross-thread mutation), and c4's cross-thread program likewise; the same-thread control
    is l05-c8-owner-guard-c4-same-control."""
    out = []
    for prog in ("owner_guards", "c4_cross_thread"):
        fx.transform(prog)
        why = needs_check(fx, prog, ("setters",))
        if why:
            raise Invalid(why)
        rc, so, se, wall = fx.run_mesh(fx.transform(prog), 2, timeout=60)
        silent = _last(r"cross-count=\s*(\S+)", so) == "4"
        out.append((prog, rc, silent))
    ok = all(not silent for _, _, silent in out)
    return (ok, "; ".join(f"{p}: rc={rc} silent-cross-mutation={s}" for p, rc, s in out), {})


@test("l05-c8-alloc-owner-ids", "C", "pass")
def t_l05_alloc_ids(fx):
    """C8 (T8, L02 C8's program): pages a worker allocates are stamped with that worker's allocator id: at 2 workers the
    futures' page owners are a subset of #{2 3} and main's page owner is 1."""
    rc, got, wall, so, se = mesh_line(fx, "alloc_owner_ids", 2, r"owners=\s*(\[.*\])", timeout=120)
    main = _last(r"main-owner=\s*(\S+)", so)
    owners = set(int(x) for x in re.findall(r"\d+", got or ""))
    ok = rc == 0 and owners and owners <= {2, 3} and main == "1"
    return (ok, f"owners={got} main-owner={main} (rc={rc}); expected a subset of #{{2 3}} and 1", {})


@test("l05-c7-kernel-direct", "C", "pass")
def t_l05_c7_kernel(fx):
    """C7 one layer down, needing no builder: kernel_bindings.py drives the committed kernel.wasm (bnd.vs, the per-thread
    binding stack) and the assembled vars module (vr-get / vr-find-str / vr-find-root / vr-put-absent) as two to four
    threads over one shared memory -- each thread reads its own binding, a thread that binds nothing reads the root,
    alter-var-root reaches only unbound threads, and racing put-absents land one value. The same host-independent
    verdict under either --host (no mesh run)."""
    rc, so, se, wall = sh([sys.executable, os.path.join(SCRIPT_DIR, "kernel_bindings.py"), "--iters", "2000"], 180)
    last = _last(r"(KERNEL-BINDINGS: .*)", so)
    fails = [ln for ln in so.splitlines() if ln.startswith("FAIL ")]
    return (rc == 0 and last is not None and not fails,
            f"{last} (rc={rc}, wall={wall:.1f}s){' ' + '; '.join(fails)[:300] if fails else ''}{se.strip()[-200:]}", {})


@test("l05-c17-brc-4w-integrity", "C", "pass")
def t_l05_c17_integrity(fx):
    """C17's correctness half: vs/bench/1brc/bench_parallel_wasm.vs over 200,000 generated rows at 1 worker and five
    times at 4 workers -- every run rc 0 with the 1-worker output, byte for byte. MEASURED 2026-10-13 (L05 round 2,
    500k rows): node at 4 workers RUN-TRIPs in a worker 5/10 runs -- "bit operation not supported for: class
    java.lang.Object", "class java.lang.Object cannot be cast to class java.lang.Number" (a number box read as another
    block: two threads on one block) -- and 1/10 under --no-alloc-id; wasmtime 0/11. The producer is the kernel
    allocator / its cross-thread paths (L03 / L04, handed off with these numbers); this row is its red on the mesh."""
    src = os.path.join(SCRIPT_DIR, "..", "..", "bench", "1brc", "bench_parallel_wasm.vs")
    data = os.path.join(fx.workdir, "brc_200k.txt")
    if not os.path.exists(data):
        _gen_brc_data(data, nlines=200000)
    tw = fx.transform("bench_parallel_wasm", src_path=src)
    rc1, so1, se1, _ = fx.run_mesh(tw, 1, args=(data, "1"), timeout=300)
    ref = [ln for ln in so1.splitlines() if ln.startswith("{") or ln.startswith("stations=")]
    if rc1 != 0 or len(ref) != 2:
        return (False, f"the 1-worker reference failed rc={rc1} {se1.strip()[-200:]!r}", {})
    bad = []
    for i in range(5):
        rc, so, se, wall = fx.run_mesh(tw, 4, args=(data, "4"), timeout=300)
        got = [ln for ln in so.splitlines() if ln.startswith("{") or ln.startswith("stations=")]
        if rc != 0 or got != ref:
            trip = re.search(r"RUN-TRIP.*", se)
            bad.append(f"run {i + 1}: rc={rc} {trip.group(0)[:160] if trip else se.strip()[-120:]!r}")
    return (not bad, f"{5 - len(bad)}/5 runs at 4 workers match the 1-worker output ({ref[1]})"
            + (f"; {'; '.join(bad)}" if bad else ""), {"fails": len(bad)})


@test("l05-c12-ks-flag", "C", "fail")
def t_l05_c12(fx):
    """C12 (T14): a worker sees the keystream flag main enabled before the first spawn: the program prints main= 1 and
    worker= 1, AND the transform emitted the adopt's ks_sync call (sidecar `ks_sync: true` -- the arm transform.py
    writes only when the program link exports ks_sync). Expected to FAIL (XFAIL) until a bake carries the L14 C7
    wiring (2026-10-13; in source: core.vs prog--js--kr-ks_* rows,
    boot.vs lk_host_roots + the ks_sync program-link export): on the committed builder js/kr.ks_enable / ks_enabled
    still trip and no program link exports ks_sync, so the adopt's sync arm is never emitted -- this row is that
    arm's red."""
    tw = fx.transform("ks_flag")
    with open(tw + ".tcb.json") as f:
        synced = json.load(f).get("ks_sync")
    rc, so, se, wall = fx.run_mesh(tw, 2, timeout=60)
    main, worker = _last(r"main=\s*(\S+)", so), _last(r"worker=\s*(\S+)", so)
    ok = rc == 0 and main == "1" and worker == "1" and synced is True
    return (ok, f"sidecar ks_sync={synced}; main={main} worker={worker} (rc={rc}) {se.strip()[-160:]!r}", {})


@test("l05-c13-concurrent-def", "C", "pass")
def t_l05_c13(fx):
    """C13 (T15): four workers each intern 1,000 distinct vars at once; main reads all 4,000 back holding their own
    values (the var table's writer lock)."""
    rc, got, wall, so, se = mesh_line(fx, "concurrent_def", 4, r"(?m)defs-ok=\s*(.*)$", timeout=120)
    ok = rc == 0 and got is not None and got.strip() == "4000 distinct= 4000"
    return (ok, f"defs-ok= {got} (rc={rc}, wall={wall:.1f}s) {se[-300:] if not ok else ''!r}", {})


@test("l05-c13-ns-race", "C", "pass")
def t_l05_ns_race(fx):
    """C13 (round 2 M3): four workers make, intern into and remove namespaces at once, and all make the same 100 shared
    namespaces: nothing is lost (Clojure: a ConcurrentHashMap of namespaces, Namespace.intern a CAS)."""
    rc, got, wall, so, se = mesh_line(fx, "ns_race", 4, r"made=\s*(.*)$", timeout=180)
    ok = rc == 0 and got is not None and got.strip() == "500 removed= 500 vars= 500 shared= 400"
    return (ok, f"made= {got} (rc={rc}, wall={wall:.1f}s) {se[-300:] if not ok else ''!r}", {})


@test("l05-c6-2arity-n1", "C", "pass")
def t_l05_n1(fx):
    """C6 (n1): the 2-arity thread-future leg posts its thunk to a worker: the spawn returns at once (< 100 ms) while the
    body sleeps 300 ms."""
    rc, got, wall, so, se = mesh_line(fx, "n1_arity2", 2, r"spawn2-ms=\s*([\d.]+)")
    s2 = float(got) if got else -1
    return (rc == 0 and 0 <= s2 < 100, f"spawn2-ms={s2:.0f} (rc={rc}); bound 100 ms", {"spawn2_ms": s2})


@test("l05-m6-closure-shapes", "C", "pass")
def t_l05_m6(fx):
    """m6: seven closure shapes (multi-arity fn ref, nested locals, closure over a vector, let-bound fn, higher-order
    closure, 3-arity call, apply) dispatch on workers and match the serial run."""
    wasm, _ = fx.compile("m6_closure_shapes")
    rc_s, so_s, se_s, _ = fx.run_serial(wasm, timeout=120)
    pat = r"r1=\s*(\S+)\s+r2=\s*(\S+)\s+r3=\s*(\S+)\s+r4=\s*(\S+)"
    ms = re.search(pat, so_s)
    if rc_s != 0 or not ms:
        raise Invalid(f"serial reference failed (rc={rc_s}): {se_s[-300:]}")
    rc, so, se, wall = fx.run_mesh(fx.transform("m6_closure_shapes"), 2, timeout=120)
    mm = re.search(pat, so)
    got = mm.groups() if mm else None
    return (rc == 0 and got == ms.groups(), f"serial={ms.groups()} mesh={got} (rc={rc})", {})


def _serial_line(prog, pat, expected, what):
    """a pool-API program on the SERIAL leg (plain wasmtime, untransformed): it compiles, runs clean, prints the line"""
    def run(fx):
        wasm, _ = fx.compile(prog)
        rc, so, se, wall = fx.run_serial(wasm, timeout=120)
        got = _last(pat, so)
        ok = rc == 0 and got is not None and got.strip() == expected
        return (ok, f"{what}: printed {got!r} (rc={rc}); expected {expected!r} {se[-200:] if not ok else ''!r}", {})
    return run


test("l05-c11-configure-pool-m1", "C", "pass")(
    _serial_line("m1_configure", r"(?m)^(.+)$", "nil", "m1: (thread-configure-pool {:threads 4}) answers nil"))
test("l05-c11-pcalls-m2", "C", "pass")(
    _serial_line("m2_pcalls", r"(?m)^(\[.*\])$", "[:a :b :c]", "m2: (thread-pcalls f g h) answers [:a :b :c]"))
test("l05-c11-shutdown-m3", "C", "pass")(
    _serial_line("m3_shutdown", r"(?m)^(.+)$", "nil", "m3: (thread-shutdown) answers nil after a join"))

# --------------------------------------------------------------------------
# 3. Performance benchmarks (P1-P6) -- F6: ratios, median of 3
# --------------------------------------------------------------------------

_NOOP_TIMES = {}  # N -> (median, [runs]) shared by P1/P2


def _noop_times(fx):
    tw = fx.transform("p1_noop")
    for n in (1, 2, 4):
        if n not in _NOOP_TIMES:
            med, runs = fx.median3(lambda: fx.run_mesh(tw, n, timeout=120)[3])
            _NOOP_TIMES[n] = (med, runs)
    return _NOOP_TIMES


@test("p1-worker-startup-sequential-spawn", "P", "pass")
def t_p1(fx):
    """P1: worker spawn must be concurrent: T(N)/T(1) ~= 1 on a no-op program.

    NOTE: the plan's 'actual' describes mesh.mjs (sequential spawn loop).
    mesh.mjs is unusable on this box (Node shared-memory bug); the Rust host
    spawns std::threads concurrently, so this is expected to PASS here and
    stands as a regression guard for the scaling-design S4.5 target.
    (Serialized _start-replay init still adds per-worker cost: see P3.)"""
    t = _noop_times(fx)
    t1, t2, t4 = t[1][0], t[2][0], t[4][0]
    r2, r4 = t2 / t1, t4 / t1
    ok = r4 < 1.5
    return (ok,
            f"no-op wall medians: 1w={t1:.2f}s 2w={t2:.2f}s 4w={t4:.2f}s; "
            f"T(2)/T(1)={r2:.2f} T(4)/T(1)={r4:.2f} (target ~=1)",
            {"t1_s": round(t1, 3), "t2_s": round(t2, 3), "t4_s": round(t4, 3),
             "r2": round(r2, 2), "r4": round(r4, 2)})


@test("p2-worker-startup-compile-per-worker", "P", "pass")
def t_p2(fx):
    """P2: marginal compile cost per extra worker ~= 0 (compile once, share).

    The Rust host compiles once into an Arc<Module> (main.rs:206); mesh.mjs
    recompiled per worker. Expected to PASS here; regression guard."""
    t = _noop_times(fx)
    t1, t4 = t[1][0], t[4][0]
    marginal_ms = (t4 - t1) / 3 * 1000
    ok = marginal_ms < 200
    return (ok,
            f"marginal startup cost per extra worker: {marginal_ms:.0f}ms "
            f"(target <200ms; 1w={t1:.2f}s 4w={t4:.2f}s)",
            {"marginal_ms_per_worker": round(marginal_ms, 1)})


def _gen_heavy_init(path, ndefs=100, per=100):
    """P3 program: _start interns ndefs*per string literals (grouped into
    ndefs vector-literal defs so compile stays fast: 10k top-level forms
    exceed the 300s compile bound) so the init replay dominates; the replay
    is serialized across workers (host init_mutex), so init-phase wall time
    grows ~linearly with N."""
    with open(path, "w") as f:
        f.write("(ns p3-heavy-init\n"
                '  "P3: _start interns N string literals; the init replay is\n'
                "   serialized across workers (host init_mutex), so init-phase\n"
                '   wall time grows ~linearly with N."\n'
                "  (:require [vs.thread :refer [thread-future thread-join]]))\n")
        for d in range(ndefs):
            strs = " ".join(f'"lit-{d}-{i}-{"x" * 40}"'
                            for i in range(per))
            f.write(f"(def chunk{d} [{strs}])\n")
        f.write('(println "heavy-init-done" (count chunk0))\n')
        # One trivial future so transform.py finds its invoke dispatcher.
        f.write('(println "probe=" (thread-join (thread-future (fn [] 1))))\n')


@test("p3-worker-startup-init-serialized", "P", "pass")
def t_p3(fx):
    """P3: vs_worker_init runs serialized across workers (host init_mutex).

    MEASUREMENT (2026-10-11): T(4)/T(1) = 1.13-1.41 (median of 3, two runs).
    The serialization is real (init_mutex in main.rs:110-141) but NOT the
    dominant startup cost for this workload: the per-worker replay is ~1s
    while fixed costs (mesh startup, main's own _start) are ~7s, so the
    ratio stays well below N. A heavier init would show more; as measured,
    the serialized init adds ~15-40% to 4-worker startup, not 4x.
    Regression guard: flags if init serialization ever dominates (>1.5x)."""
    prog_path = os.path.join(fx.workdir, "p3_heavy_init.vs")
    if not os.path.exists(prog_path):
        _gen_heavy_init(prog_path)
    tw = fx.transform("p3_heavy_init", src_path=prog_path)
    times = {}
    for n in (1, 2, 4):
        med, runs = fx.median3(lambda n=n: fx.run_mesh(tw, n, timeout=300)[3])
        times[n] = (med, runs)
    t1, t2, t4 = times[1][0], times[2][0], times[4][0]
    r2, r4 = t2 / t1, t4 / t1
    ok = r4 < 1.5
    return (ok,
            f"heavy-init wall medians: 1w={t1:.2f}s 2w={t2:.2f}s 4w={t4:.2f}s; "
            f"T(2)/T(1)={r2:.2f} T(4)/T(1)={r4:.2f} (serialized init adds "
            f"~{(r4 - 1) * 100:.0f}% to 4-worker startup)",
            {"t1_s": round(t1, 3), "t2_s": round(t2, 3), "t4_s": round(t4, 3),
             "r2": round(r2, 2), "r4": round(r4, 2)})


def _gen_brc_data(path, nlines=10000):
    import random
    rnd = random.Random(42)
    stations = [f"station-{i}" for i in range(200)]
    with open(path, "w") as f:
        for _ in range(nlines):
            f.write(f"{rnd.choice(stations)};{rnd.uniform(-50, 50):.1f}\n")


@test("p4-worker-init-replay-duplicated-work", "P", "fail")
def t_p4(fx):
    """P4: _start replay re-slurps input + re-runs the merge per worker.
    Each _start execution prints SLURP-DONE-MARKER (the slurp is top-level, so
    marker count == slurp count): must be 1; per-worker replay cost ~= 0.
    Today: 1+N markers, T(N) grows with N."""
    tw = fx.transform("p4_slurp_init")
    data = os.path.join(fx.workdir, "p4_data.txt")
    if not os.path.exists(data):
        _gen_brc_data(data)
    results = {}
    for n in (1, 2, 4):
        med, runs = fx.median3(
            lambda n=n: fx.run_mesh(tw, n, args=(data,), timeout=300)[3])
        # marker count from a fresh single run (LAST line is main's, but we
        # count ALL markers: 1 main + N worker replays).
        rc, so, se, _ = fx.run_mesh(tw, n, args=(data,), timeout=300)
        markers = so.count("SLURP-DONE-MARKER")
        results[n] = (med, markers)
    t1, t2, t4 = results[1][0], results[2][0], results[4][0]
    r4 = t4 / t1
    counts = {n: results[n][1] for n in results}
    ok = all(c == 1 for c in counts.values()) and r4 < 1.5
    return (ok,
            f"slurp count (markers): {counts} (target 1); wall medians "
            f"1w={t1:.2f}s 2w={t2:.2f}s 4w={t4:.2f}s T(4)/T(1)={r4:.2f}",
            {"counts": counts, "t1_s": round(t1, 3), "t4_s": round(t4, 3),
             "r4": round(r4, 2)})


def _parse_ms(out):
    # LAST ms= line is main's (worker replays print first).
    m = _last(r"ms=\s*([\d.]+)", out)
    return float(m) if m else None


@test("p5-write-window-clock-single-cell-rmw", "P", "fail")
def t_p5(fx):
    """P5: write-window clock -- 1+ atomic RMW per store op on slab cell 53320.
    Assertion: 4 workers beat the serial reference (scaling not dominated by
    single-cell coherence traffic). Plus the A/B: no-op the clock RMW in a
    WAT copy; output must be bit-identical; report the recovered fraction.
    TIMING uses harness wall time (the guest clock reports 0 under the mesh
    host); the program's checksum line is used only for the A/B identity."""
    wasm, _ = fx.compile("p5_store_bench")
    tw = fx.transform("p5_store_bench")

    def serial_ms():
        rc, so, _, wall = fx.run_serial(wasm, args=("bench",), timeout=600)
        ck = _last(r"checksum=\s*(\S+)", so)
        if rc != 0 or ck != "160000":
            raise TestError(f"serial reference failed (rc={rc}, checksum={ck})")
        return wall * 1000

    def par_ms(n):
        rc, so, _, wall = fx.run_mesh(tw, n, args=("bench",), timeout=600)
        ck = _last(r"checksum=\s*(\S+)", so)
        if rc != 0 or ck != "160000":
            raise TestError(f"{n}w run failed (rc={rc}, checksum={ck})")
        return wall * 1000

    serial = statistics.median([serial_ms() for _ in range(3)])
    par = {}
    for n in (1, 2, 4):
        par[n] = statistics.median([par_ms(n) for _ in range(3)])
    sp = {n: serial / par[n] for n in par}
    ok = sp[4] > 1.0

    # A/B: no-op the clock RMW (i64.atomic.rmw.add on cell 53320) in a WAT copy.
    ab_detail = "A/B skipped"
    ab_numbers = {}
    try:
        wat = fx.wat_of(tw, "p5_threads")
        pat = re.compile(
            r"i32\.const 53320\s*\n\s*i64\.const 65536\s*\n\s*i64\.atomic\.rmw\.add")
        n_rmw = len(pat.findall(wat))
        if n_rmw:
            # The 3-line sequence pushes its own operands and yields [i64];
            # no-op it with a constant (the following `drop` still applies).
            wat_ab = pat.sub("i64.const 0", wat)
            ab_wat_path = os.path.join(fx.workdir, "p5_ab.wat")
            ab_wasm_path = os.path.join(fx.workdir, "p5_ab.threads.wasm")
            with open(ab_wat_path, "w") as f:
                f.write(wat_ab)
            rc, so, se, _ = sh(["wat2wasm", "--enable-threads",
                                "--enable-exceptions", ab_wat_path,
                                "-o", ab_wasm_path], 120)
            if rc == 0:
                shutil.copy(tw + ".tcb.json", ab_wasm_path + ".tcb.json")
                _, so1, _, w1 = fx.run_mesh(tw, 2, args=("bench",), timeout=600)
                _, so2, _, w2 = fx.run_mesh(ab_wasm_path, 2,
                                            args=("bench",), timeout=600)
                ms1, ms2 = w1 * 1000, w2 * 1000
                # LAST checksum lines are main's (worker replays print first).
                ck1 = _last(r"checksum=\s*(\S+)", so1)
                ck2 = _last(r"checksum=\s*(\S+)", so2)
                identical = (ck1 is not None and ck1 == ck2 == "160000")
                rec = (ms1 - ms2) / ms1 if ms1 else None
                ab_detail = (f"A/B: {n_rmw} clock-RMW site(s) no-op'd; output "
                             f"{'BIT-IDENTICAL' if identical else 'DIFFERS'} "
                             f"(checksum {ck1 or '?'}); "
                             f"2w stock={ms1:.0f}ms no-clock={ms2:.0f}ms "
                             f"recovered={rec * 100:.1f}%" if rec else "")
                ab_numbers = {"ab_rmw_sites": n_rmw,
                              "ab_identical": bool(identical),
                              "ab_recovered_frac": round(rec, 3) if rec else None}
            else:
                ab_detail = f"A/B wat2wasm failed: {se[-300:]}"
        else:
            ab_detail = "A/B: no i32.const 53320 + i64.atomic.rmw.add pattern found"
    except TestError as e:
        ab_detail = f"A/B error: {e}"

    detail = (f"store-bench wall medians: serial={serial:.0f}ms "
              f"1w={par[1]:.0f}ms 2w={par[2]:.0f}ms 4w={par[4]:.0f}ms; "
              f"speedups vs serial: 1w={sp[1]:.2f}x 2w={sp[2]:.2f}x "
              f"4w={sp[4]:.2f}x (target 4w>1). {ab_detail}")
    numbers = {"serial_ms": round(serial, 1),
               "w1_ms": round(par[1], 1), "w2_ms": round(par[2], 1),
               "w4_ms": round(par[4], 1),
               "speedup_4w": round(sp[4], 2)}
    numbers.update(ab_numbers)
    return (ok, detail, numbers)


@test("p6-future-dispatch-latency-and-slot-exhaustion", "P", "pass")
def t_p6a(fx):
    """P6a: dispatch latency -- bench-canon.vs `latency` mode: 10k sequential
    thread-future/thread-join round trips. Serial (F2) vs 1/2/4 workers;
    per-round-trip overhead must be a small constant multiple of serial."""
    canon = os.path.join(WASM_THREADS, "bench-canon.vs")  # DO NOT modify
    wasm, _ = fx.compile("bench_canon", src_path=canon)
    rc_s, so_s, _, _ = fx.run_serial(wasm, args=("latency",), timeout=900)
    if rc_s != 0 or "latency done" not in so_s:
        return (False, f"INVALID: serial latency ref failed (rc={rc_s}): "
                       f"{so_s[-200:]}", {})
    # serial wall measured by the harness (program prints no timing)
    _, _, _, serial_wall = fx.run_serial(wasm, args=("latency",), timeout=900)
    tw = fx.transform("bench_canon", src_path=canon)
    lat = {}
    for n in (1, 2, 4):
        med, runs = fx.median3(
            lambda n=n: fx.run_mesh(tw, n, args=("latency",), timeout=900)[3])
        lat[n] = (med, runs)
    per_rt = {n: lat[n][0] / 10000 * 1e6 for n in lat}
    serial_rt = serial_wall / 10000 * 1e6
    mult = {n: per_rt[n] / serial_rt for n in per_rt}
    ok = mult[1] < 20
    detail = (f"per-round-trip medians: serial={serial_rt:.1f}us "
              f"1w={per_rt[1]:.1f}us 2w={per_rt[2]:.1f}us 4w={per_rt[4]:.1f}us; "
              f"multiples of serial: 1w={mult[1]:.1f}x (target <20x)")
    return (ok, detail,
            {"serial_rt_us": round(serial_rt, 1),
             "w1_rt_us": round(per_rt[1], 1), "w2_rt_us": round(per_rt[2], 1),
             "w4_rt_us": round(per_rt[4], 1), "w1_mult": round(mult[1], 1)})


# p6b (800 futures in flight, then joined) is l05-c4-p6-slots-under-2s: the same program under C4's bound.

# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# L03 allocator mesh tests (a1-a13) — the L03 plan's
# C3, C4, C13, C16, C18, C19, C32, C33, C36-C42.
# All expect="fail" until L05's mesh hosts (vs-mesh Python + mesh.mjs)
# and the names resolution land; the kernel halves are pinned by the
# linked tests in vs/test-xfail/allocator/ (moving to vs/test/vs/).
# ---------------------------------------------------------------------------

def _num(pat, text):
    v = _last(pat, text)
    return float(v) if v is not None else None


def _distinct_total(so):
    d = _num(r"distinct= (\d+)", so)
    t = _num(r"total= (\d+)", so)
    return (int(d) if d is not None else None,
            int(t) if t is not None else None)


@test("a1-distinct-offsets", "A", "fail")
def t_a1(fx):
    """C3: 4 workers x 40,000 live class-4 blocks -> 160,000 distinct
    offsets, ids set and with --no-alloc-id (unset/shared path)."""
    tw = fx.transform("a1_distinct_offsets")
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=600)
    d, t = _distinct_total(so)
    ok1 = (rc == 0 and d == 160000 and t == 160000)
    rc2, so2, se2, wall2 = fx.run_mesh(tw, 4, timeout=600, flags=("--no-alloc-id",))
    d2, t2 = _distinct_total(so2)
    ok2 = (rc2 == 0 and d2 == 160000 and t2 == 160000)
    return (ok1 and ok2,
            f"ids-set: distinct={d} total={t} rc={rc}; "
            f"--no-alloc-id: distinct={d2} total={t2} rc={rc2} "
            f"(want 160000/160000 both)",
            {"distinct": d, "total": t, "distinct_unset": d2, "total_unset": t2})


@test("a2-cross-free-reclaim", "A", "fail")
def t_a2(fx):
    """C4 mesh half: worker 2 frees worker 1's full page (queued);
    worker 1's re-allocation drains it back — region-delta 0, all
    reclaimed."""
    tw = fx.transform("a2_cross_free_reclaim")
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=600)
    d = _num(r"region-delta= (\d+)", so)
    m = list(re.finditer(r"reclaimed= (\d+)/(\d+)", so))
    k, n = (int(m[-1].group(1)), int(m[-1].group(2))) if m else (None, None)
    ok = (rc == 0 and d == 0 and k is not None and k == n)
    return (ok, f"region-delta={d} reclaimed={k}/{n} rc={rc} (want 0, k==n)",
            {"region_delta": d, "reclaimed": k, "of": n})


@test("a3-rq-hammer", "A", "fail")
def t_a3(fx):
    """C13 mesh half: 2,000 rounds of foreign-free storms over one
    class-14 page; after the final drain: live 0, queue cursors equal,
    0 fallback clears, 0 lost frees."""
    tw = fx.transform("a3_rq_hammer")
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=1200)
    live = _num(r"live= (\d+)", so)
    rr = _num(r"rq-read= (\d+)", so)
    rw = _num(r"rq-write= (\d+)", so)
    fb = _num(r"fallback= (\d+)", so)
    lost = _num(r"lost= (\d+)", so)
    ok = (rc == 0 and live == 0 and rr is not None and rr == rw
          and fb == 0 and lost == 0)
    return (ok,
            f"live={live} rq-read={rr} rq-write={rw} fallback={fb} "
            f"lost={lost} rc={rc} (want 0, read==write, 0, 0)",
            {"live": live, "rq_read": rr, "rq_write": rw,
             "fallback": fb, "lost": lost})


def _func_body(wat, idx):
    """The full text of `(func (;idx;) ...)` in a wasm2wat rendering (balanced parens, string-aware), or
    None -- the static-half reader the a4 row always assumed existed."""
    st = wat.find(f"(func (;{idx};)")
    if st < 0:
        return None
    depth = 0
    i = st
    in_str = False
    while i < len(wat):
        c = wat[i]
        if c == '"' and wat[i - 1] != "\\":
            in_str = not in_str
        elif not in_str:
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    break
        i += 1
    return wat[st:i + 1]


def _export_func_idx(wat, name):
    """The func index a module export names, in a wasm2wat rendering."""
    m = re.search(r'\(export "' + re.escape(name) + r'" \(func (\d+)\)\)', wat)
    if not m:
        raise TestError(f"no export {name!r} in the module")
    return int(m.group(1))


def _release_index(fx, prog_name):
    """The linked index of the kernel's alloc_release_thread_pages in prog_name's compiled module, resolved
    from the artifact the way transform.py resolves it (the .names sidecar carries no kernel names): the
    module's own export of the name when the link writes one; else the program-runtime row
    `program/prog:vs.core/rt-alloc-release-pages` -- when that row is a live function its body is
    (cbox_i32 (kernel/alloc_release_thread_pages)), so its one non-box call target is the hook. Raises
    TestError when no channel resolves."""
    wasm, _names = fx.compile(prog_name)
    wat = fx.wat_of(wasm, prog_name + "_plain")
    try:
        return _export_func_idx(wat, "alloc_release_thread_pages")
    except TestError:
        pass
    wrap = fx.func_index(prog_name, "program/prog:vs.core/rt-alloc-release-pages")
    body = _func_body(wat, wrap)
    box = fx.func_index(prog_name, "program/leg:runtime.box-i32")
    calls = [int(x) for x in re.findall(r"\bcall (\d+)", body or "")]
    targets = sorted(set(calls))
    if len(calls) != 2 or len(targets) != 2 or box not in targets:
        raise TestError(f"rt-alloc-release-pages does not resolve the hook (calls={calls})")
    return targets[0] if targets[1] == box else targets[1]


@test("a4-release-adopt", "A", "pass")
def t_a4(fx):
    """C16 + C18 race + C19 static half: the transformed module's
    vs_worker_loop calls alloc_release_thread_pages on the shutdown
    branch (the hook's index resolved from the artifact itself — the
    link's export when a builder writes one, else the live
    program-runtime row's call target; the .names sidecar carries no
    kernel names); worker 2 adopts
    worker 1's released page (owner becomes allocator id 3 = worker id 2
    + 1, L02's contract; no new region); after
    worker 1 releases 4 pages, 4 workers x 5,000 blocks are distinct."""
    tw = fx.transform("a4_release_adopt")
    static_ok = False
    static_detail = "alloc_release_thread_pages does not resolve"
    try:
        rel_idx = _release_index(fx, "a4_release_adopt")
        wat = fx.wat_of(tw, "a4_threads")
        loop_idx = _export_func_idx(wat, "vs_worker_loop")
        body = _func_body(wat, loop_idx)
        static_ok = (f"call {rel_idx}" in body)
        static_detail = (f"vs_worker_loop body contains 'call {rel_idx}'"
                         if static_ok else
                         f"vs_worker_loop body lacks 'call {rel_idx}'")
    except TestError as e:
        static_detail = str(e)
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=900)
    owner = _num(r"adopted-owner= (\d+)", so)
    delta = _num(r"region-delta= (\d+)", so)
    d, t = _distinct_total(so)
    mesh_ok = (rc == 0 and owner == 3 and delta == 0
               and d == 20000 and t == 20000)
    return (static_ok and mesh_ok,
            f"static: {static_detail}; mesh: adopted-owner={owner} "
            f"region-delta={delta} distinct={d} total={t} rc={rc} "
            f"(want owner 3, delta 0, 20000/20000)",
            {"static_ok": static_ok, "adopted_owner": owner,
             "region_delta": delta, "distinct": d, "total": t})


@test("a5-region-claims", "A", "fail")
def t_a5(fx):
    """C32: 4 workers claim 8 class-14 pages each — region counter
    advances exactly 32 and the claimed pages are 32 distinct."""
    tw = fx.transform("a5_region_claims")
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=900)
    d = _num(r"region-delta= (\d+)", so)
    n = _num(r"distinct-pages= (\d+)", so)
    ok = (rc == 0 and d == 32 and n == 32)
    return (ok, f"region-delta={d} distinct-pages={n} rc={rc} (want 32/32)",
            {"region_delta": d, "distinct_pages": n})


@test("a6-shared-first-region", "A", "fail")
def t_a6(fx):
    """C33 mesh half: 4 workers' first class-6 blocks share one region
    (one owned 64 KB sub-page + adopted orphan siblings): delta 1."""
    tw = fx.transform("a6_shared_first_region")
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=600)
    d = _num(r"region-delta= (\d+)", so)
    ok = (rc == 0 and d == 1)
    return (ok, f"region-delta={d} rc={rc} (want 1)", {"region_delta": d})


def _printed_metric(fx, prog, pat, workers, timeout=900):
    tw = fx.transform(prog)
    vals = []
    for _ in range(3):
        rc, so, se, wall = fx.run_mesh(tw, workers, timeout=timeout)
        v = _num(pat, so)
        if v is None:
            raise TestError(f"{prog} @{workers}w: no '{pat}' line (rc={rc})")
        vals.append(v)
    return statistics.median(vals), vals


@test("a7-p1-convoy", "P", "fail")
def t_a7(fx):
    """C36 (P1): per-worker ms for 200,000 class-4 allocs, 4 workers
    vs 1 — ratio <= 2.0 (median of 3 runs each)."""
    m1, _ = _printed_metric(fx, "a7_p1_convoy", r"per-worker-ms= ([0-9.eE+-]+)", 1)
    m4, _ = _printed_metric(fx, "a7_p1_convoy", r"per-worker-ms= ([0-9.eE+-]+)", 4)
    ratio = m4 / m1 if m1 else None
    ok = ratio is not None and ratio <= 2.0
    return (ok, f"per-worker-ms 1w={m1:.1f} 4w={m4:.1f} ratio={ratio} (want <= 2.0)",
            {"ms_1w": m1, "ms_4w": m4, "ratio": ratio})


@test("a8-p2-classes", "P", "fail")
def t_a8(fx):
    """C37 (P2): same-class vs distinct-class allocation time at 4
    workers — ratio <= 1.25."""
    tw = fx.transform("a8_p2_classes")
    same_l, dist_l = [], []
    for _ in range(3):
        rc, so, se, wall = fx.run_mesh(tw, 4, timeout=900)
        s = _num(r"same-ms= ([0-9.eE+-]+)", so)
        d = _num(r"distinct-ms= ([0-9.eE+-]+)", so)
        if s is None or d is None:
            raise TestError(f"a8: missing ms lines (rc={rc})")
        same_l.append(s)
        dist_l.append(d)
    s, d = statistics.median(same_l), statistics.median(dist_l)
    ratio = s / d if d else None
    ok = ratio is not None and ratio <= 1.25
    return (ok, f"same-ms={s:.1f} distinct-ms={d:.1f} ratio={ratio} (want <= 1.25)",
            {"same_ms": s, "distinct_ms": d, "ratio": ratio})


@test("a9-p3-owned-vs-atomic", "P", "fail")
def t_a9(fx):
    """C38 (P3/P7), serial: 500,000 alloc+free pairs, id unset
    (ATOMIC-ONLY) vs id set (OWNED-PLAIN) — owned/atomic <= 0.5."""
    wasm, _ = fx.compile("a9_p3_owned_vs_atomic")
    owned_l, atomic_l = [], []
    for _ in range(3):
        rc, so, se, wall = fx.run_serial(wasm, timeout=900)
        o = _num(r"owned-ms= ([0-9.eE+-]+)", so)
        a = _num(r"atomic-ms= ([0-9.eE+-]+)", so)
        if o is None or a is None:
            raise TestError(f"a9: missing ms lines (rc={rc})")
        owned_l.append(o)
        atomic_l.append(a)
    o, a = statistics.median(owned_l), statistics.median(atomic_l)
    ratio = o / a if a else None
    ok = ratio is not None and ratio <= 0.5
    return (ok, f"owned-ms={o:.1f} atomic-ms={a:.1f} ratio={ratio} (want <= 0.5)",
            {"owned_ms": o, "atomic_ms": a, "ratio": ratio})


@test("a10-p4-page-claims", "P", "fail")
def t_a10(fx):
    """C39 (P4): 64 fresh class-14 page claims per worker, 4 workers
    vs 1 — ratio <= 1.5."""
    m1, _ = _printed_metric(fx, "a10_p4_page_claims", r"claim-ms= ([0-9.eE+-]+)", 1)
    m4, _ = _printed_metric(fx, "a10_p4_page_claims", r"claim-ms= ([0-9.eE+-]+)", 4)
    ratio = m4 / m1 if m1 else None
    ok = ratio is not None and ratio <= 1.5
    return (ok, f"claim-ms 1w={m1:.1f} 4w={m4:.1f} ratio={ratio} (want <= 1.5)",
            {"ms_1w": m1, "ms_4w": m4, "ratio": ratio})


@test("a11-p5-frees", "P", "fail")
def t_a11(fx):
    """C40 (P5): freeing 200,000 own class-4 blocks, 4 workers vs 1 —
    ratio <= 2.0."""
    m1, _ = _printed_metric(fx, "a11_p5_frees", r"free-ms= ([0-9.eE+-]+)", 1)
    m4, _ = _printed_metric(fx, "a11_p5_frees", r"free-ms= ([0-9.eE+-]+)", 4)
    ratio = m4 / m1 if m1 else None
    ok = ratio is not None and ratio <= 2.0
    return (ok, f"free-ms 1w={m1:.1f} 4w={m4:.1f} ratio={ratio} (want <= 2.0)",
            {"ms_1w": m1, "ms_4w": m4, "ratio": ratio})


@test("a12-p6-churn", "P", "fail")
def t_a12(fx):
    """C41 (P6): 8 allocate/free-all/release cycles of 50,000 class-4 blocks
    across 4 workers — the region counter advances only in cycle 0
    (region growth tracks the live set; the live set is empty at every
    release)."""
    tw = fx.transform("a12_p6_churn")
    rc, so, se, wall = fx.run_mesh(tw, 4, timeout=900)
    m = list(re.finditer(r"deltas= \[([0-9 ]+)\]", so))
    deltas = ([int(x) for x in m[-1].group(1).split()] if m else None)
    ok = (rc == 0 and deltas is not None and len(deltas) == 8
          and all(x == 0 for x in deltas[1:]))
    return (ok, f"deltas={deltas} rc={rc} (want d1..d7 all 0)",
            {"deltas": deltas})


@test("a13-p8-class15", "P", "fail")
def t_a13(fx):
    """C42 (P8): 5,000 class-15 string builds per worker, 4 workers
    vs 1 — ratio <= 2.0."""
    m1, _ = _printed_metric(fx, "a13_p8_class15", r"c15-ms= ([0-9.eE+-]+)", 1)
    m4, _ = _printed_metric(fx, "a13_p8_class15", r"c15-ms= ([0-9.eE+-]+)", 4)
    ratio = m4 / m1 if m1 else None
    ok = ratio is not None and ratio <= 2.0
    return (ok, f"c15-ms 1w={m1:.1f} 4w={m4:.1f} ratio={ratio} (want <= 2.0)",
            {"ms_1w": m1, "ms_4w": m4, "ratio": ratio})


# L13 async-futures: the mesh-leg tests of the L13 plan (tests/async_futures.py)
import async_futures  # noqa: E402
@test("l07-atom-swap-contention-converges", "L", "pass")
def t_l07_atoms(fx):
    """L07 C5 + C6: W workers x 5,000 (swap! a inc) on one atom converge to exactly W x 5,000 (W = 2 and 4), and
    strings held by workers that run statement swaps while another worker resets the atom are read back whole.
    `expect` is "pass": the swap! entries are compare-and-swap loops in the baked builder (the committed
    valuescript.wasm); a read-apply-blind-write swap! would lose updates here with probability ~1. The verdict is
    unobserved by the work that wrote it (the mesh leg is the coordinator's); the first run decides whether this
    stays "pass"."""
    tw = fx.transform("l07_atom_contention")
    details = []
    ok = True
    for w in (2, 4):
        rc, so, se, wall = fx.run_mesh(tw, w, args=(str(w),), timeout=300)
        final = _last(r"final=\s*(\d+)", so)
        held = _last(r"held-whole=\s*(\S+)", so)
        good = (rc == 0 and final is not None and int(final) == w * 5000
                and held == "true")
        ok = ok and good
        details.append(f"W={w}: final={final} (want {w * 5000}) held-whole={held} "
                       f"(rc={rc}, wall={wall:.1f}s)")
        if rc != 0:
            details[-1] += f"; stderr tail: {se[-300:]}"
    return (ok, "; ".join(details), {})


@test("d56-unpinned-peek-race", "L", "pass")
def t_d56_unpinned_peek(fx):
    """D56 and its class (2026-11-10): a runtime read of an atom another thread writes takes a pin before it reads, so
    no scope keeps a version a writer has already freed. 4 workers x 3000 per mode, three runs each: memo
    (prog-h-memo-call's cache reads) and note (prog-h-type-note!'s swap! through prog-h-state-swap-loop!, whose operand
    check peeked the registry unpinned). Each run must print `ok= true` and the tally must count unheld=0.
    MEASURED on pair 756da5f9 before the fix: memo unheld=1 in 2 of 3 runs, note 0 of 3 (the swap-loop site shows in
    the vanilla 1BRC 5M/4w probe instead: unheld=1 in 3 of 10)."""
    tw = fx.transform("unpinned_peek_race")
    details, ok = [], True
    for mode in ("memo", "note"):
        for i in range(3):
            rc, so, se, wall = fx.run_mesh(tw, 4, args=(mode, "3000"), timeout=300,
                                           env_extra={"VS_MESH_TALLY_STATS": "1", "VS_MESH_STATS": "1"})
            res = _last(r"RESULT\s+\S+\s+ok=\s*(\S+)", so)
            uh = _last(r"unheld=(\d+)", se)
            good = rc == 0 and res == "true" and uh == "0"
            ok = ok and good
            details.append(f"{mode} #{i + 1}: ok={res} unheld={uh} (rc={rc}, wall={wall:.1f}s)"
                           + ("" if rc == 0 else f"; stderr tail: {se[-200:]!r}"))
    return (ok, "; ".join(details), {})


@test("l09-c11-array-contention-mesh", "L", "pass")
def t_l09_c11(fx):
    """L09 C11 constraint 5 (mesh leg): one writer sweeps a 1,000-element eventually-linear array for 100 rounds, waking
    the parked relinearizations every round, while four readers aclone it in a loop; every clone is one version (round+1
    on a prefix, round on the rest): `array-contention: PASS clones= <n>`, zero violations, no trap."""
    rc, got, wall, so, se = mesh_line(fx, "array_contention", 5, r"array-contention:\s*(.*)$", timeout=300)
    return (rc == 0 and got is not None and got.startswith("PASS"),
            f"array-contention: {got} (rc={rc}, wall={wall:.1f}s) {se[-300:]!r}", {})


# L09 core-census (M1, round 5): the concurrent half of every vs/test/core-census file that no `vs test` run can supply (one
# hostless thread cannot rendezvous with itself, a `future` runs eagerly on the calling thread). One row per file; each
# program prints `cc-<id>: PASS` for its own assertions (the file's, spelled through a `chk` accumulator). The file's header
# names its row. cc_misc_03's worker half is l06-c1-par-equals-serial-mesh's `on-worker=` (above).
L09_CC_ROWS = [
    # name, program, workers, line key, what
    ("l09-cc-auto-03-mesh", "l09_cc_auto_03", 2, "cc-auto-03",
     "auto-par>>: the value matches the sequential computation and a map body ran on a worker (XFAIL: no chunk reaches a worker "
     "over chain18's gen2; chain19's gen2 traps a worker at n=4096 -- L06's engine)"),
    ("l09-cc-pool-02-mesh", "l09_cc_pool_02", 2, "cc-pool-02",
     "the CORE thread-pcalls spelling: ordered [1 2 3], every body on a worker, the caller not one"),
    ("l09-cc-pool-03-mesh", "l09_cc_pool_03", 2, "cc-pool-03",
     "thread-shutdown answers nil after a pcalls and the process exits"),
    ("l09-cc-stream-04-mesh", "l09_cc_stream_04", 3, "cc-stream-04",
     "rendezvous handoff both arrival orders and 100 sequential handoffs"),
    ("l09-cc-stream-05-mesh", "l09_cc_stream_05", 2, "cc-stream-05",
     "offer! never parks: false with no taker, true with a parked worker, false when closed"),
    ("l09-cc-stream-07-mesh", "l09_cc_stream_07", 5, "cc-stream-07",
     "worker-to-worker rendezvous and 4 writers x 250 handoffs on one stream, 1000/1000 once each"),
    ("l09-cc-wait-02-mesh", "l09_cc_wait_02", 6, "cc-wait-02",
     "poll-any / poll-all never block over genuinely pending members"),
    ("l09-cc-wait-03-mesh", "l09_cc_wait_03", 3, "cc-wait-03",
     "wait-any blocks for the first settling member and answers its [vf value]"),
    ("l09-cc-wait-04-mesh", "l09_cc_wait_04", 4, "cc-wait-04",
     "wait-all blocks until the last member settles and answers the values in member order"),
]
L09_CC_EXPECT = {"l09-cc-auto-03-mesh": "fail"}     # L06's engine, measured 2026-10-14 (the row's note)
for _n, _p, _w, _k, _what in L09_CC_ROWS:
    test(_n, "L", L09_CC_EXPECT.get(_n, "pass"))(want_line(_p, _w, r"%s:\s*(.*)$" % _k, "PASS", _what, needs=("core-hooks",), timeout=240))

# G1 Y2b (2026-10-31): a future's slot holds what it carries -- the closure a thread-future posts until a worker has run it,
# the task's result from the task's unit end until the joiner that wins the claim takes it (transform.py $vs_run_task /
# $vs_vfuture_claim_ok; thread.vs mesh-spawn* links rt-take / rt-unit-end-hold into every vs.thread program). MEASURED on
# pair c3b47e11 before the fix: the first row's program tripped 7/20 runs on wasmtime and 3/20 on node (ClassCastException
# #object[]: a worker invoked the reused block of a closure its poster's scope had freed); the second's failed 20/20 under the
# old transform (CCE, ArityException, a worker trap, or bad= 3000: results freed under the joiner). The deftest twin:
# vs/test/vs/future_join_hold_test.vs (vs mesh … --workers 2). One run here is one sample of a race; the deftest's
# 200-round row is the amplified one.
G1_Y2B_ROWS = [
    # name, program, workers, pattern, expected, what
    ("g1-y2b-mapv-spawn-mapv-join", "g1_y2a_cce_min", 2, r"rs=\s*(.*)$", "[[0 7]]",
     "one future posted from inside mapv's fn and joined through mapv answers [[0 7]] (the posted closure held until run)"),
    ("g1-y2b-result-xfer", "g1_y2a_result_xfer", 2, r"bad=\s*(\S+)", "0",
     "two tasks' 3000-entry results read back whole after main allocates (each result held until its joiner takes it)"),
]
for _n, _p, _w, _pat, _exp, _what in G1_Y2B_ROWS:
    test(_n, "L", "pass")(want_line(_p, _w, _pat, _exp, _what, timeout=240))


@test("l04-c06-deref-pin-mesh", "A", "pass")
def t_l04_c06(fx):
    """L04 C6 (mesh leg): a worker that loops @a while another swaps sees only whole versions the writer published."""
    rc, got, wall, so, se = mesh_line(fx, "l04_c06_deref_pin_mesh", 2, r"deref-pin-mesh:\s*(.*)$", timeout=300)
    return (rc == 0 and got == "PASS", f"deref-pin-mesh: {got} (rc={rc}, wall={wall:.1f}s) {se[-300:]!r}", {})


@test("l04-c14-foreign-page-free-mesh", "A", "pass")
def t_l04_c14(fx):
    """L04 C14 (mesh leg): a retired block on a page another thread owns is freed through that page's return queue."""
    rc, got, wall, so, se = mesh_line(fx, "l04_c14_foreign_page_free_mesh", 2, r"foreign-page-free-mesh:\s*(.*)$",
                                      timeout=300)
    return (rc == 0 and got == "PASS", f"foreign-page-free-mesh: {got} (rc={rc}, wall={wall:.1f}s) {se[-300:]!r}", {})


# --------------------------------------------------------------------------
# L06 auto-parallel: the engine's mesh rows. Every row needs
# `par-hooks` (the builder's core.vs calls prog-h-future-spawn / -join / -worker?): on a builder that inlined them
# the row reads INVALID, never PASS.
# --------------------------------------------------------------------------
L06_LOAD_MAX = 1.0            # C10: the 1-minute load before each timed run, else INVALID (the audit's numbers were taken at load 3-11)


def _l06_ok_lines(so):
    return [ln.strip() for ln in so.splitlines() if ln.startswith("l06-c1 ") and " ok=" in ln]


@test("l06-c1-par-equals-serial-mesh", "C", "pass")
def t_l06_c1(fx):
    """L06 C1 (mesh leg): =>> / => / pmap / pmap-sync / auto-par>> / par-xf-apply answer the serial reference's elements
    in order under the mesh at 2 and 4 workers -- every `l06-c1 <name> n=<n> ok=` line true, the three runs' ok lines
    identical, `spawned` >= 2 under the mesh, and a chunk fn observed on a worker (`on-worker= true`: the worker half of
    test/core-census/cc_misc_03_test.vs, L09's CC-MISC-03)."""
    wasm, _ = fx.compile("l06_par_equals_serial")
    tw = fx.transform("l06_par_equals_serial")
    why = needs_check(fx, "l06_par_equals_serial", ("par-hooks",))
    if why:
        raise Invalid(why)
    runs = {0: fx.run_serial(wasm, timeout=600)}
    for w in (2, 4):
        runs[w] = fx.run_mesh(tw, w, timeout=600)
    ref = _l06_ok_lines(runs[0][1])
    bad, spawned = [], {}
    for w, (rc, so, se, wall) in runs.items():
        lines = _l06_ok_lines(so)
        if rc != 0:
            bad.append(f"{w}w rc={rc}: {se[-200:]!r}")
        false = [ln for ln in lines if not ln.endswith("ok=true")]
        if not lines or false:
            bad.append(f"{w}w: {len(false)} case(s) false or no case line: {false[:3]}")
        if w and lines != ref:
            bad.append(f"{w}w: the ok lines differ from the serial run's ({len(lines)} vs {len(ref)})")
        sp = _last(r"l06-c1 spawned=\s*(\d+)", so)
        spawned[w] = sp
        if w:
            if sp is None or int(sp) < 2:
                bad.append(f"{w}w: spawned={sp} < 2 (nothing reached a worker)")
            if _last(r"l06-c1 on-worker=\s*(\S+)", so) != "true":
                bad.append(f"{w}w: no chunk fn ran on a worker (on-worker=)")
    detail = (f"C1 {len(ref)} cases serial; spawned serial/2w/4w = {spawned.get(0)}/{spawned.get(2)}/{spawned.get(4)}; "
              f"walls {runs[0][3]:.1f}s/{runs[2][3]:.1f}s/{runs[4][3]:.1f}s")
    return (not bad, detail if not bad else detail + " -- " + "; ".join(bad), {"spawned_2w": spawned.get(2), "spawned_4w": spawned.get(4)})


@test("l06-c7-available-processors-mesh", "C", "pass")
def t_l06_c7(fx):
    """L06 C7 / C16 (mesh leg): (available-processors) answers 1 under plain wasmtime, 2 and 4 under --workers 2 / 4
    (the LAST `l06-c7 procs=` line is main's), and @(thread-warm-pool!) (`l06-c16 pool=`) equals it in every run."""
    wasm, _ = fx.compile("l06_available_processors")
    tw = fx.transform("l06_available_processors")
    why = needs_check(fx, "l06_available_processors", ("par-hooks",))
    if why:
        raise Invalid(why)
    got = {}
    for w in (0, 2, 4):
        rc, so, se, wall = (fx.run_serial(wasm) if w == 0 else fx.run_mesh(tw, w))
        got[w] = (rc, _last(r"l06-c7 procs=\s*(\S+)", so), _last(r"l06-c16 pool=\s*(\S+)", so),
                  _last(r"l06-c16 realized=\s*(\S+)", so))
    want = {0: (0, "1", "1", "true"), 2: (0, "2", "2", "true"), 4: (0, "4", "4", "true")}
    ok = got == want
    detail = f"C7/C16 procs,pool per run (serial/2w/4w): {got[0][1:3]}/{got[2][1:3]}/{got[4][1:3]} (rc {got[0][0]}/{got[2][0]}/{got[4][0]}); expected 1,1 / 2,2 / 4,4"
    return (ok, detail, {"procs_2w": got[2][1], "procs_4w": got[4][1]})


@test("l06-c10-engine-speedup", "P", "pass")
def t_l06_c10(fx):
    """L06 C10 (mesh leg, a quiet box): (pmap cpu-burn (range 10000)) and (=>> (range 10000) (map cpu-burn) (filter odd?)
    (vec)) run at 4 workers in at most half the serial time and no worker count runs slower than the next-smaller one --
    harness wall time, medians of 3, serial = the untransformed module under plain wasmtime, parallel at --workers 1 2 4;
    the checksum identical across all four or INVALID; a parallel run whose `spawned` < 2 is INVALID (it dispatched
    nothing); the 1-minute load read before each run must be below L06_LOAD_MAX or the run is INVALID, not FAIL. The
    medians and ratios are printed whatever the verdict (the 2026-10-12 audit's 10.2 / 37.1 / 89.3 s against 11.8 s
    serial were taken at load 3-11)."""
    wasm, _ = fx.compile("l06_pmap_speedup")
    tw = fx.transform("l06_pmap_speedup")
    why = needs_check(fx, "l06_pmap_speedup", ("par-hooks",))
    if why:
        raise Invalid(why)

    def one(mode, workers):
        load = load_1min()
        if load is not None and load >= L06_LOAD_MAX:
            raise Invalid(f"1-minute load {load:.2f} >= {L06_LOAD_MAX} before the {mode} {workers}w run: the ratios are not "
                          f"judged on a loaded box")
        if workers == 0:
            rc, so, se, wall = fx.run_serial(wasm, args=(mode,), timeout=900)
        else:
            rc, so, se, wall = fx.run_mesh(tw, workers, args=(mode,), timeout=900)
        ck = _last(r"l06-c10 \S+ checksum=\s*(\S+)", so)
        sp = _last(r"l06-c10 spawned=\s*(\d+)", so)
        if rc != 0 or ck is None:
            raise TestError(f"{mode} {workers}w failed rc={rc}: {(so[-200:] + ' | ' + se[-300:])!r}")
        return wall, ck, int(sp or 0)

    numbers, bad, lines = {}, [], []
    for mode in ("pmap", "pipeline"):
        med, cks, sps = {}, set(), {}
        for w in (0, 1, 2, 4):
            vals = [one(mode, w) for _ in range(3)]
            med[w] = statistics.median([v[0] for v in vals])
            cks.update(v[1] for v in vals)
            sps[w] = min(v[2] for v in vals)
        if len(cks) != 1:
            raise Invalid(f"{mode}: the checksums differ across the runs: {sorted(cks)}")
        if any(sps[w] < 2 for w in (1, 2, 4)):
            raise Invalid(f"{mode}: a parallel run dispatched nothing (spawned {sps})")
        r4 = (med[0] / med[4]) if med[4] else 0.0
        mono = med[1] >= med[2] >= med[4]
        lines.append(f"{mode}: serial={med[0]:.2f}s 1w={med[1]:.2f}s 2w={med[2]:.2f}s 4w={med[4]:.2f}s serial/4w={r4:.2f}x "
                     f"(>= 2.0) monotonic={'yes' if mono else 'NO'} spawned 1w/2w/4w={sps[1]}/{sps[2]}/{sps[4]} checksum={next(iter(cks))}")
        if not (r4 >= 2.0 and mono):
            bad.append(mode)
        numbers.update({f"{mode}_serial_s": med[0], f"{mode}_1w_s": med[1], f"{mode}_2w_s": med[2], f"{mode}_4w_s": med[4],
                        f"{mode}_serial_over_4w": r4})
    return (not bad, "; ".join(lines) + ("" if not bad else f" -- FAIL: {bad}"), numbers)


async_futures.register(test, _last, needs_check, Invalid)


def load_1min():
    try:
        with open("/proc/loadavg") as f:
            return float(f.read().split()[0])
    except (OSError, ValueError, IndexError):
        return None


def run_one(fx, name, cat, expect, fn):
    """one test: its own run record, its verdict (C2: CRASH and TIMEOUT override whatever the test expected)"""
    fx.runs = []
    try:
        ok, detail, numbers = fn(fx)
        r = Result(name, cat, expect, bool(ok), detail, numbers)
    except Invalid as e:
        r = Result(name, cat, expect, False, f"INVALID: {e}", getattr(e, "numbers", {}))
        r._verdict_override = "INVALID"
    except TestError as e:
        r = Result(name, cat, expect, False, f"HARNESS SETUP FAILED: {e}", {})
        r._verdict_override = "INVALID"
    except Exception as e:  # noqa: BLE001 -- never let one test kill the suite
        import traceback
        r = Result(name, cat, expect, False,
                   f"HARNESS EXCEPTION: {e}\n{traceback.format_exc(limit=3)}", {})
        r._verdict_override = "INVALID"
    timed = [x for x in fx.runs if x[2]]
    crashed = [x for x in fx.runs if x[1]]
    if timed:
        r._verdict_override = "TIMEOUT"
        r.detail += f" [TIMEOUT: {len(timed)} of {len(fx.runs)} mesh run(s) did not finish in their bound]"
    elif crashed:
        r._verdict_override = "CRASH"
        r.detail += (f" [CRASH: {len(crashed)} of {len(fx.runs)} mesh run(s): rc={crashed[0][0]} "
                     f"{crashed[0][3]!r}]")
    return r


UNEXPECTED = ("FAIL", "XPASS", "CRASH", "TIMEOUT", "INVALID", "ERROR")


def summarize(results, t_all):
    print("=" * 70)
    print(f"{'test':55} {'verdict':8} secs")
    counts = {}
    for r, dt in results:
        counts[r.verdict] = counts.get(r.verdict, 0) + 1
        print(f"{r.name:55} {r.verdict:8} {dt:5.1f}")
    print("=" * 70)
    print(f"total {len(results)} in {time.time() - t_all:.0f}s: " +
          " ".join(f"{k}={v}" for k, v in sorted(counts.items())))
    perf = [(r, dt) for r, dt in results if r.category == "P" and r.numbers]
    if perf:
        print("\nperf numbers:")
        for r, dt in perf:
            print(f"  {r.name}: " + " ".join(f"{k}={v}" for k, v in r.numbers.items()))
    return [r for r, _ in results if r.verdict in UNEXPECTED]


SELF_TESTS = [
    # (name, program, expect, the verdict the harness must give)
    ("st-pass", "st_ok", "pass", "PASS"),
    ("st-fail", "st_wrong", "pass", "FAIL"),
    ("st-xfail", "st_wrong", "fail", "XFAIL"),
    ("st-xpass", "st_ok", "fail", "XPASS"),
    ("st-crash-expected-fail", "st_trap", "fail", "CRASH"),
    ("st-timeout", "st_sleep", "pass", "TIMEOUT"),
    ("st-invalid", "st_missing_program", "pass", "INVALID"),
]


def _c17_canned(load, wall_x, wrong_at=None):
    """a stand-in Fixture for `t_l05_c17_scaling`: serial 10.0 s wall and CPU; N workers' wall = wall_x[N] x serial, the
    CPU critical path = main 0.1 s + the slowest of N workers sharing the serial work (the 1-worker run does all of it);
    the workers-count in `wrong_at` answers wrongly. Nothing is run: only the verdict logic of the real row."""
    class Canned:
        workdir = tempfile.gettempdir()
        max_load = 1.5
        host = "canned"
        runs = []

        def compile(self, name, src_path=None):
            return ("canned.wasm", "")

        def transform(self, name, src_path=None):
            return "canned.threads.wasm"

        def run_serial_host(self, wasm, args=(), timeout=0):
            return 0, "{A=1}\nstations=1\n", "", 10.0, 10.0

        def run_mesh(self, tw, n, args=(), timeout=0, env_extra=None):
            so = "{A=2}\nstations=1\n" if n == wrong_at else "{A=1}\nstations=1\n"
            se = f"stats host=canned wall_ms=1 cpu_ms[0]=100 " + " ".join(
                f"cpu_ms[{i + 1}]={int(10000 / n)}" for i in range(n)) + "\n"
            return (1 if n == wrong_at else 0), so, se, 10.0 * wall_x[n]
    fx = Canned()
    fx.runs = []
    fx._load = load
    return fx


C17_SELF_TESTS = [
    # (name, load, wall x serial at 1/2/4 workers, worker count that answers wrongly, verdict it must give, numbers kept)
    ("c17-clean-quiet-pass", 0.2, {1: 1.0, 2: 0.2, 4: 0.2}, None, "PASS", False),
    ("c17-1w-at-5x-fail", 0.2, {1: 5.0, 2: 0.2, 4: 0.2}, None, "FAIL", False),
    ("c17-wrong-answer-quiet-fail", 0.2, {1: 1.0, 2: 0.2, 4: 0.2}, 4, "FAIL", False),
    ("c17-wrong-answer-loaded-fail", 6.0, {1: 1.0, 2: 0.2, 4: 0.2}, 4, "FAIL", False),
    ("c17-clean-loaded-invalid-keeps-numbers", 6.0, {1: 1.0, 2: 0.2, 4: 0.2}, None, "INVALID", True),
]


def c17_self_test():
    """the C17 row's verdict logic through the real `t_l05_c17_scaling` and `run_one`, on canned runs (no host): a wrong
    answer is FAIL even on a loaded box (M3); one worker at 5.00x serial wall is FAIL (M2, C1's 1.30x leg); a clean run
    on a loaded box is INVALID and its Result still carries the numbers (N2). Returns the count of wrong verdicts."""
    global load_1min, _gen_brc_data
    saved = (load_1min, _gen_brc_data)
    bad = 0
    try:
        _gen_brc_data = lambda path, nlines=0: None
        for name, load, wall_x, wrong, want, keeps in C17_SELF_TESTS:
            load_1min = lambda ld=load: ld
            fx = _c17_canned(load, wall_x, wrong)
            r = run_one(fx, name, "S", "pass", t_l05_c17_scaling)
            good = r.verdict == want and (not keeps or "w1_wall_x" in r.numbers)
            bad += 0 if good else 1
            print(f"{'ok  ' if good else 'BAD '} {name}: verdict {r.verdict} (must be {want}"
                  f"{', numbers kept' if keeps else ''}) -- {r.detail[:140]}", flush=True)
    finally:
        load_1min, _gen_brc_data = saved
    return bad


def self_test(fx):
    """C2: five synthetic programs (a right answer, a wrong answer, a wasm trap, a sleep past its bound, and one that
    does not exist) give the seven verdicts; a trap in a test expected to fail reads CRASH, never XFAIL."""
    def make(prog):
        def fn(fx):
            tw = fx.transform(prog)
            rc, so, se, wall = fx.run_mesh(tw, 1, timeout=8)
            got = _last(r"answer=\s*(\S+)", so)
            return (rc == 0 and got == "42", f"answer={got} rc={rc}", {})
        return fn
    bad = 0
    t_all = time.time()
    results = []
    for name, prog, expect, want in SELF_TESTS:
        t0 = time.time()
        r = run_one(fx, name, "S", expect, make(prog))
        results.append((r, time.time() - t0))
        good = r.verdict == want
        bad += 0 if good else 1
        print(f"{'ok  ' if good else 'BAD '} {name}: verdict {r.verdict} (must be {want}) -- {r.detail[:160]}",
              flush=True)
    print(f"\nself-test: {len(SELF_TESTS) - bad}/{len(SELF_TESTS)} verdicts as they must be on host {fx.host}")
    cbad = c17_self_test()
    print(f"c17 self-test: {len(C17_SELF_TESTS) - cbad}/{len(C17_SELF_TESTS)} verdicts as they must be (canned runs)")
    return bad == 0 and cbad == 0


def main():
    ap = argparse.ArgumentParser(description="Threads subsystem test suite (the mesh leg)")
    ap.add_argument("--host", choices=sorted(HOSTS), default="wasmtime",
                    help="the mesh host: wasmtime (vs/term/hosts/wasmtime/vs-mesh) or node (vs/wasm-threads/mesh.mjs)")
    ap.add_argument("--workdir", default=None,
                    help="artifact dir (default: /tmp/threads-tests/run-<ts>-<host>)")
    ap.add_argument("--only", nargs="*", default=None,
                    help="run only tests whose name contains any of these")
    ap.add_argument("--category", nargs="*", default=None,
                    choices=["C", "P", "M", "N", "A", "L"],
                    help="run only these categories")
    ap.add_argument("--no-perf", action="store_true",
                    help="skip P-category tests")
    ap.add_argument("--max-load", type=float, default=1.5,
                    help="a timing test refuses to judge (INVALID) when the 1-minute load is above this")
    ap.add_argument("--self-test", action="store_true",
                    help="check the verdict logic on five synthetic programs")
    args = ap.parse_args()

    workdir = args.workdir or os.path.join(
        "/tmp", "threads-tests", f"run-{int(time.time())}-{args.host}")
    fx = Fixture(workdir, args.host)
    fx.max_load = args.max_load
    print(f"workdir: {workdir}")
    print(f"mesh host: {args.host}: {' '.join(fx.host_cmd)}")
    print(f"load (1 min): {load_1min()}")
    print(f"repo: {REPO}\n", flush=True)

    if args.self_test:
        sys.exit(0 if self_test(fx) else 1)

    selected = []
    for name, cat, expect, fn in TESTS:
        if args.category and cat not in args.category:
            continue
        if args.no_perf and cat == "P":
            continue
        if args.only and not any(p in name for p in args.only):
            continue
        selected.append((name, cat, expect, fn))
    if not selected:
        sys.exit("no tests selected")

    results = []
    t_all = time.time()
    for name, cat, expect, fn in selected:
        t0 = time.time()
        print(f"--- [{cat}] {name} (expect {expect}) ...", flush=True)
        r = run_one(fx, name, cat, expect, fn)
        dt = time.time() - t0
        results.append((r, dt))
        print(f"[{r.verdict}] {name} ({dt:.1f}s)\n    {r.detail}\n", flush=True)

    unexpected = summarize(results, t_all)
    if unexpected:
        print(f"\n{len(unexpected)} UNEXPECTED result(s) on host {args.host}: " +
              ", ".join(f"{r.name} ({r.verdict})" for r in unexpected))
        sys.exit(1)
    print(f"\nall results as expected on host {args.host}.")
    sys.exit(0)


if __name__ == "__main__":
    main()
