#!/usr/bin/env python3
"""mesh_host_test.py — vs-mesh's own contract, on modules small enough to read.

    python3 test-hosts/wasmtime/mesh_host_test.py [--host <vs-mesh>] [--only <case>]

A mesh run can end six ways (main returns, main leaves through proc_exit, main traps, a worker traps, a worker leaves
through proc_exit, a worker answers a non-zero status), and the host owes each its exit code and, for the failures,
its `vs-mesh: crash:` line. It also owes the program its argv and stdout, every worker its thread ids (the transform's
setter and the sidecar's, `--no-alloc-id` holding back the allocator's alone), and `vs_thread_init` the worker count.
Each case here is one hand-written module that exports the five names the protocol calls (wasm-threads/transform.py
writes the real ones) and checks one of those from the inside. Every case runs on both of the host's engine paths:
vs_wt's direct binding and the `wasmtime` package's own layer (VS_MESH_DIRECT=0).

The last cases are the kept compiled form (vs_mesh_host.load_module): not kept for a module written a moment ago,
kept once it has settled, used on the next run, and never used for a module that changed under the same path.

Needs wat2wasm (wabt) on the PATH and the `wasmtime` package. Exit 0 when every case passes.
Python 3 standard library.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
HOST = os.path.join(HERE, "..", "..", "term", "hosts", "wasmtime", "vs-mesh")
TCB = 65536

MODULE = """(module
  (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "args_sizes_get" (func $args_sizes (param i32 i32) (result i32)))
  (import "env" "memory" (memory 2 16 shared))
  (export "memory" (memory 0))
  (global $wid (mut i32) (i32.const 0))
  (global $alloc (mut i32) (i32.const 0))
  (global $x (mut i32) (i32.const 0))
  (data (i32.const 1024) "hi\\n")
  (data (i32.const 1040) "\\00\\04\\00\\00\\03\\00\\00\\00")
  (func (export "vs_mesh_set_worker_id") (param i32) (global.set $wid (local.get 0)))
  (func (export "alloc_set_current_thread_id") (param i32) (global.set $alloc (local.get 0)))
  (func (export "x_set_current_thread_id") (param i32) (global.set $x (local.get 0)))
  (func (export "vs_thread_init") (param i32) (i32.atomic.store (i32.const 65536) (local.get 0)))
  (func (export "vs_mesh_shutdown")
    (i32.atomic.store (i32.const 65540) (i32.const 1))
    (drop (memory.atomic.notify (i32.const 65540) (i32.const 64))))
  ;; a worker's wait for the shutdown flag
  (func $park
    (block $out (loop $l
      (br_if $out (i32.atomic.load (i32.const 65540)))
      (drop (memory.atomic.wait32 (i32.const 65540) (i32.const 0) (i64.const -1)))
      (br $l))))
  (func $nap (param $ms i32)
    (drop (memory.atomic.wait32 (i32.const 65600) (i32.const 0)
                                (i64.mul (i64.extend_i32_u (local.get $ms)) (i64.const 1000000)))))
  ;; worker w: its three ids into cells 2048, 2304, 2560 (+ 4w), the arrivals' count at 2040, then the case's own
  (func (export "vs_worker_loop") (param $tcb i32) (param $w i32) (result i32)
    (i32.atomic.store (i32.add (i32.const 2048) (i32.shl (local.get $w) (i32.const 2))) (global.get $wid))
    (i32.atomic.store (i32.add (i32.const 2304) (i32.shl (local.get $w) (i32.const 2))) (global.get $alloc))
    (i32.atomic.store (i32.add (i32.const 2560) (i32.shl (local.get $w) (i32.const 2))) (global.get $x))
    (drop (i32.atomic.rmw.add (i32.const 2040) (i32.const 1)))
    (drop (memory.atomic.notify (i32.const 2040) (i32.const 1)))
    %(worker)s
    (call $park)
    (i32.const 0))
  ;; main's wait for every worker to have arrived, then each worker's ids: exit 90, 91 or 92 names the wrong one
  (func $check (param $alloc_plus i32)
    (local $c i32) (local $w i32) (local $n i32)
    (local.set $n (i32.atomic.load (i32.const 65536)))
    (block $out (loop $l
      (local.set $c (i32.atomic.load (i32.const 2040)))
      (br_if $out (i32.ge_u (local.get $c) (local.get $n)))
      (drop (memory.atomic.wait32 (i32.const 2040) (local.get $c) (i64.const -1)))
      (br $l)))
    (block $done (loop $l
      (br_if $done (i32.ge_u (local.get $w) (local.get $n)))
      (if (i32.ne (i32.load (i32.add (i32.const 2048) (i32.shl (local.get $w) (i32.const 2))))
                  (i32.add (local.get $w) (i32.const 1)))
        (then (call $exit (i32.const 90))))
      (if (i32.ne (i32.load (i32.add (i32.const 2304) (i32.shl (local.get $w) (i32.const 2))))
                  (i32.mul (local.get $alloc_plus) (i32.add (local.get $w) (i32.const 2))))
        (then (call $exit (i32.const 91))))
      (if (i32.ne (i32.load (i32.add (i32.const 2560) (i32.shl (local.get $w) (i32.const 2))))
                  (i32.add (local.get $w) (i32.const 1)))
        (then (call $exit (i32.const 92))))
      (local.set $w (i32.add (local.get $w) (i32.const 1)))
      (br $l))))
  (func (export "_start")
    %(main)s))
"""

SIDECAR = ('{"tcb_base": 65536, "tcb_size": 64, "mem_initial": 2, "mem_maximum": 16, "ks_sync": true, '
           '"setters": ["x_set_current_thread_id", "alloc_set_current_thread_id", "a_setter_this_module_lacks"]}\n')

W0_TRAPS = "(if (i32.eqz (local.get $w)) (then unreachable))"
W0_STATUS = "(if (i32.eqz (local.get $w)) (then (return (i32.const 1))))"
W0_EXITS = "(if (i32.eqz (local.get $w)) (then (call $exit (i32.const 5))))"
NAP = "(call $nap (i32.const 400))"

# name, main's body, worker's body, the host's arguments after the module, rc, a line stderr must hold, stdout
CASES = [
    ("returns", "(call $check (i32.const 1))", "", ["--workers", "4"], 0, None, b""),
    ("one-worker", "(call $check (i32.const 1))", "", ["--workers", "1"], 0, None, b""),
    ("worker-count", "(call $check (i32.const 1)) (call $exit (i32.atomic.load (i32.const 65536)))", "",
     ["--workers", "3"], 3, None, b""),
    ("no-alloc-id", "(call $check (i32.const 0))", "", ["--workers", "4", "--no-alloc-id"], 0, None, b""),
    ("proc-exit", "(call $exit (i32.const 7))", "", ["--workers", "4"], 7, None, b""),
    ("proc-exit-0", "(call $exit (i32.const 0))", "", ["--workers", "4"], 0, None, b""),
    ("stdout", "(drop (call $fd_write (i32.const 1) (i32.const 1040) (i32.const 1) (i32.const 1056)))", "",
     ["--workers", "2"], 0, None, b"hi\n"),
    ("argv", "(drop (call $args_sizes (i32.const 3000) (i32.const 3004))) (call $exit (i32.load (i32.const 3000)))",
     "", ["--workers", "2", "--", "a", "b c"], 3, None, b""),
    ("main-traps", "unreachable", "", ["--workers", "4"], 134, "vs-mesh: crash: main trapped", b""),
    ("worker-traps", NAP, W0_TRAPS, ["--workers", "4"], 134, "vs-mesh: crash: worker 1 trapped", b""),
    ("worker-status", NAP, W0_STATUS, ["--workers", "4"], 1, "vs-mesh: crash: worker 1: the globals image", b""),
    ("worker-exits", NAP, W0_EXITS, ["--workers", "4"], 5, "vs-mesh: crash: worker 1 called proc_exit(5)", b""),
]


def build(d, name, main, worker):
    wat = os.path.join(d, name + ".wat")
    wasm = os.path.join(d, name + ".threads.wasm")
    with open(wat, "w") as f:
        f.write(MODULE % {"main": main, "worker": worker})
    subprocess.run(["wat2wasm", "--enable-threads", wat, "-o", wasm], check=True)
    with open(wasm + ".tcb.json", "w") as f:
        f.write(SIDECAR)
    return wasm


def run(host, wasm, args, env, direct):
    e = dict(env)
    if not direct:
        e["VS_MESH_DIRECT"] = "0"
    return subprocess.run([sys.executable, host, wasm] + args, env=e, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          timeout=60)


def main():
    host, only = HOST, None
    argv = sys.argv[1:]
    while argv:
        a = argv.pop(0)
        if a == "--host":
            host = argv.pop(0)
        elif a == "--only":
            only = argv.pop(0)
        else:
            sys.exit(__doc__)
    if not shutil.which("wat2wasm"):
        sys.exit("mesh_host_test: wat2wasm (wabt) is not on the PATH")
    d = tempfile.mkdtemp(prefix="mesh-host-test.")
    env = {"PATH": os.environ["PATH"], "HOME": os.environ.get("HOME", "/"), "XDG_CACHE_HOME": os.path.join(d, "cache")}
    kept = os.path.join(d, "cache", "vs-mesh")
    failed = 0

    def report(ok, name, path, detail):
        nonlocal failed
        failed += 0 if ok else 1
        print(f"{'ok  ' if ok else 'FAIL'} {name:15} {path:8} {detail}")

    try:
        for name, body, worker, args, rc, line, out in CASES:
            if only and name != only:
                continue
            wasm = build(d, name, body, worker)
            for direct in (True, False):
                p = run(host, wasm, args, env, direct)
                err = p.stderr.decode("utf-8", "replace")
                ok = p.returncode == rc and p.stdout == out and (line is None or line in err) \
                    and (line is not None or "crash" not in err)
                report(ok, name, "direct" if direct else "package",
                       f"rc {p.returncode}" + ("" if ok else f" (want {rc}) stdout {p.stdout!r} stderr {err[-300:]!r}"))

        if not only or only == "sidecar":
            wasm = build(d, "nosidecar", "(call $check (i32.const 1))", "")
            os.unlink(wasm + ".tcb.json")
            for direct in (True, False):
                p = run(host, wasm, ["--workers", "2"], env, direct)
                ok = p.returncode == 1 and b"vs-mesh: crash: missing TCB sidecar" in p.stderr
                report(ok, "sidecar", "direct" if direct else "package", f"rc {p.returncode}")

        if not only or only == "not-wasm":
            wasm = build(d, "notwasm", "(call $check (i32.const 1))", "")
            with open(wasm, "wb") as f:
                f.write(b"this is not a module")
            for direct in (True, False):
                p = run(host, wasm, ["--workers", "2"], env, direct)
                ok = p.returncode == 1 and b"vs-mesh: crash: cannot compile" in p.stderr
                report(ok, "not-wasm", "direct" if direct else "package", f"rc {p.returncode}")

        if not only or only == "kept":
            # the kept compiled form: one module path, first exiting 11, then rewritten to exit 12
            shutil.rmtree(kept, ignore_errors=True)
            tenv = dict(env, VS_MESH_TIMES="1")
            wasm = build(d, "kept", "(call $exit (i32.const 11))", "")
            p = run(host, wasm, ["--workers", "2"], tenv, True)
            n = len(os.listdir(kept)) if os.path.isdir(kept) else 0
            report(p.returncode == 11 and n == 0, "kept", "young", f"rc {p.returncode}, {n} kept (want 0: just written)")
            time.sleep(2.2)
            p = run(host, wasm, ["--workers", "2"], tenv, True)
            n = len(os.listdir(kept)) if os.path.isdir(kept) else 0
            report(p.returncode == 11 and n == 1 and b"module[compiled]" in p.stderr, "kept", "settled",
                   f"rc {p.returncode}, {n} kept (want 1, compiled this run)")
            p = run(host, wasm, ["--workers", "2"], tenv, True)
            report(p.returncode == 11 and b"module[aot]" in p.stderr, "kept", "reused", f"rc {p.returncode}")
            p = run(host, wasm, ["--workers", "2"], tenv, False)
            report(p.returncode == 11 and b"module[aot]" in p.stderr, "kept", "package", f"rc {p.returncode}")
            build(d, "kept", "(call $exit (i32.const 12))", "")
            p = run(host, wasm, ["--workers", "2"], tenv, True)
            report(p.returncode == 12, "kept", "rewritten", f"rc {p.returncode} (want 12: the module changed)")
            time.sleep(2.2)
            p = run(host, wasm, ["--workers", "2"], tenv, True)
            n = len(os.listdir(kept)) if os.path.isdir(kept) else 0
            report(p.returncode == 12 and n == 1, "kept", "replaced", f"rc {p.returncode}, {n} kept (want 1)")
            p = run(host, wasm, ["--workers", "2"], dict(tenv, VS_MESH_NO_AOT="1"), True)
            report(p.returncode == 12 and b"module[compiled]" in p.stderr, "kept", "off", f"rc {p.returncode}")
    finally:
        shutil.rmtree(d, ignore_errors=True)
    print(f"mesh_host_test: {'PASS' if not failed else f'{failed} FAILED'}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
