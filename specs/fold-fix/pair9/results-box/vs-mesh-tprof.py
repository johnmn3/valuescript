#!/usr/bin/env python3
import time as _T, sys; _t0=_T.time()
"""vs-mesh — the wasmtime mesh host: a thread-transformed VS program on N OS threads over one shared memory.

    vs-mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]

The module is the output of vs/wasm-threads/transform.py (its sidecar `<module>.tcb.json` is read, never guessed).
The host embeds wasmtime through the published `wasmtime` package (a wheel of the engine's prebuilt C library: no
Rust build; scripts/ensure-wasm-toolchain pins `wasmtime==45.0.0`, the CLI's line) and does the protocol's steps
and nothing the program means:

  * creates ONE shared memory (the sidecar's initial/maximum pages, grown to hold the TCB) and ONE compiled module;
  * N+1 OS threads, each its own Store and instance over that memory with its own WASI (stdio and environment
    inherited, `/` preopened as `/`, `program` and the arguments after `--` as argv) — wasmtime runs the wasm of every
    thread in parallel (the package's ctypes calls release the GIL);
  * every worker stamps its thread ids (the sidecar's `setters`, the real ones the link exports; the transform's own
    `vs_mesh_set_worker_id`), reaches the READY barrier, and waits at GO;
  * main (thread 0) runs `vs_thread_init(N)` after EVERY instance exists — instantiation re-executes the active data
    segments into the shared memory, the TCB is initialized after the last of them — then `_start`;
  * a worker calls the exported `vs_worker_loop(tcb, id)` and blocks on its own queue. A worker does not replay
    `_start`: it adopts the globals image main publishes at its first spawn (transform.py, WORKER INIT);
  * when main returns (or exits through proc_exit) the host calls `vs_mesh_shutdown`, which sets the flag and wakes
    every parked worker, waits for the workers up to a short grace, and exits with main's code. A worker's status 1 (the
    globals image does not match this module) or trap fails the run at once, named, rc != 0 — a crash is never silent
    and never a hang.

The exit code: main's (proc_exit), 134 for a wasm trap (the CLI's), 1 for a host error or a worker failure.

THE ONE PACKAGE DEFECT it works around (wasmtime-py 45.0.0, measured 2026-10-12): handing a SharedMemory to a
Linker raises `TypeError: incompatible types, LP_LP_wasmtime_sharedmemory instance instead of LP_wasmtime_sharedmemory
instance` — `_sharedmemory.py:78` wraps the pointer twice. `_as_extern` below is the one-line override, until a fixed
package is pinned.

Python 3 standard library plus `wasmtime`; POSIX.
"""
import ctypes
import json
import os
import sys
import threading
import time

try:
    import wasmtime
    from wasmtime import (Config, Engine, ExitTrap, Limits, Linker, MemoryType, Module, SharedMemory, Store, Trap,
                          WasiConfig, WasmtimeError)
    from wasmtime import _ffi as ffi
except ImportError as e:   # the package is the host's engine; say how to get it
    sys.stderr.write(f"vs-mesh: the `wasmtime` package is not importable ({e}); install it with "
                     f"`pip install wasmtime==45.0.0` (vs/scripts/ensure-wasm-toolchain)\n")
    sys.exit(1)


def _as_extern(self):
    union = ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return ffi.wasmtime_extern_t(ffi.WASMTIME_EXTERN_SHAREDMEMORY, union)


SharedMemory._as_extern = _as_extern

WASM_STACK = 64 * 1024 * 1024        # the CLI's -W max-wasm-stack
THREAD_STACK = 128 * 1024 * 1024     # native stack per OS thread (wasm runs on it); virtual until touched
GRACE_S = 2.0                        # how long main's exit waits for workers before the process ends them


def say(msg):
    sys.stderr.write(f"vs-mesh: {msg}\n")
    sys.stderr.flush()


def die(code, msg):
    """a run that fails for a host-level reason (a trap, a worker that failed, a module that cannot load): the line
    starts `vs-mesh: crash:` so a harness tells it from the program's own exit (vs/wasm-threads/tests/run.py, C2)"""
    say(f"crash: {msg}")
    os._exit(code)


def usage():
    sys.stderr.write("usage: vs-mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]\n")
    sys.exit(2)


def parse(argv):
    if not argv or argv[0] in ("-h", "--help"):
        usage()
    path, workers, no_alloc, prog_args = argv[0], 3, False, []
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "--workers":
            i += 1
            try:
                workers = int(argv[i])
            except (IndexError, ValueError):
                usage()
        elif a == "--no-alloc-id":
            no_alloc = True
        elif a == "--":
            prog_args = argv[i + 1:]
            break
        else:
            sys.stderr.write(f"vs-mesh: unknown argument: {a}\n")
            usage()
        i += 1
    if workers < 1:
        sys.stderr.write("vs-mesh: --workers must be at least 1\n")
        usage()
    return path, workers, no_alloc, prog_args


def load_sidecar(path):
    side = path + ".tcb.json"
    try:
        with open(side) as f:
            return json.load(f)
    except OSError:
        die(1, f"missing TCB sidecar {side}: run vs/wasm-threads/transform.py first (refusing to guess the TCB address)")


class Inst:
    """one OS thread's store and instance over the shared memory"""

    def __init__(self, engine, module, shmem, prog_args):
        self.store = Store(engine)
        wasi = WasiConfig()
        wasi.argv = ["program"] + list(prog_args)
        wasi.inherit_env()
        wasi.inherit_stdin()
        wasi.inherit_stdout()
        wasi.inherit_stderr()
        wasi.preopen_dir("/", "/")
        self.store.set_wasi(wasi)
        linker = Linker(engine)
        linker.define_wasi()
        linker.define(self.store, "env", "memory", shmem)
        self.instance = linker.instantiate(self.store, module)
        self.exports = self.instance.exports(self.store)

    def has(self, name):
        try:
            self.exports[name]
            return True
        except KeyError:
            return False

    def call(self, name, *args):
        return self.exports[name](self.store, *args)

    def stamp(self, wid, sidecar, no_alloc):
        """the thread ids of a worker: the transform's own worker id, then the link's real setters. --no-alloc-id skips
        the allocator's setter ALONE (the unset condition of L03 C3: every allocation takes the shared atomic path);
        the other setters are still called, so that run does not also turn the owner guards off (Act 5 BUILD 3b, X3b /
        U10 (2): it used to skip all four)"""
        self.call("vs_mesh_set_worker_id", wid)
        for name in sidecar.get("setters", []):
            if no_alloc and name == "alloc_set_current_thread_id":
                continue
            if self.has(name):
                self.call(name, wid + 1 if name == "alloc_set_current_thread_id" else wid)


def trap_text(e):
    # the whole trap string, not its first line: a trap's backtrace rides in the
    # lines after the first, and truncating here is what left F1's backtrace
    # uncaptured in the fix-wave-a logs (2026-10-16)
    return str(e).strip() or type(e).__name__


def main():
    path, nworkers, no_alloc, prog_args = parse(sys.argv[1:])
    side = load_sidecar(path)
    tcb_base, tcb_size = side["tcb_base"], side["tcb_size"]
    if tcb_base % 4:
        die(1, "the TCB address is not 4-byte aligned")
    try:
        with open(path, "rb") as f:
            wasm = f.read()
    except OSError as e:
        die(1, f"cannot read {path}: {e}")

    cfg = Config()
    cfg.wasm_threads = True
    cfg.wasm_exceptions = True
    cfg.shared_memory = True
    cfg.max_wasm_stack = WASM_STACK
    # the C API refuses a max_wasm_stack above the async stack size (default 2 MiB); the package has no setter
    ffi.wasmtime_config_async_stack_size_set(cfg.ptr(), WASM_STACK * 2)
    # THE INLINER (vs/scripts/vs-wasm-leg --help) is not set here: D-OPT-3's ruling names the mesh's host, but neither
    # the package's Config nor the C library under it (45.0.0: 50 wasmtime_config_* exports, none for inlining) has a
    # setter, so the line above has no counterpart for it. Named, not worked around;
    # `vs mesh` says so when VS_INLINING=1 asks for it.
    if not os.environ.get("VS_MESH_NO_CACHE"):
        try:
            cfg.cache = True
        except Exception:
            pass
    # perf-1brc-revive (2026-10-24) measurement knobs, env-gated, default off: VS_MESH_OPT=none|speed|speed_and_size
    # sets cranelift's opt level explicitly (the package's default is not stated; the CLI's is speed), VS_MESH_PROFILER=
    # perfmap writes /tmp/perf-<pid>.map so `perf` symbolizes the JIT frames of a mesh run
    if os.environ.get("VS_MESH_OPT"):
        cfg.cranelift_opt_level = os.environ["VS_MESH_OPT"]
    if os.environ.get("VS_MESH_PROFILER"):
        cfg.profiler = os.environ["VS_MESH_PROFILER"]
    engine = Engine(cfg)
    try:
        sys.stderr.write("TPROF b205 %.1f\n" % ((_T.time()-_t0)*1000))
        module = Module(engine, wasm)
        sys.stderr.write("TPROF a205 %.1f\n" % ((_T.time()-_t0)*1000))
    except WasmtimeError as e:
        die(1, f"cannot compile {path}: {trap_text(e)}")
    shmem = SharedMemory(engine, MemoryType(Limits(side["mem_initial"], side["mem_maximum"]), shared=True))
    need = tcb_base + tcb_size
    have = shmem.data_len()
    if have < need:
        shmem.grow((need - have + 65535) // 65536)
    base_addr = ctypes.addressof(shmem.data_ptr().contents)

    # perf-1brc-stream (2026-10-24): VS_MESH_MMAP=1 serves the eve-mmap DOORBELL (vs/hosts/eve-mmap/NOTES.md: the last wasm
    # page, 0x7FFF0000, version word 1 at +52, VS_EVE_DOORBELL in the environment) with ONE op of its own, 10 MAP-RANGE:
    # a file's byte range mapped MAP_PRIVATE | MAP_FIXED | MAP_POPULATE over a window the program reserved — the file's
    # pages appear in the program's slab straight from the page cache, no WASI call, no copy — +8 addr (64 KiB aligned),
    # +16 len (a 4 KiB multiple), +24 the file OFFSET (a 4 KiB multiple), +48/+64 the path; the answer +32 0 or errno,
    # +40 the file's size; the part of the range past the file's last page is mapped anonymous (zeros) so a word read
    # past the data never faults. Op 4 UNMAP (+8 addr, +16 len) restores an anonymous mapping. The thread polls the state
    # word (100 µs) — the C host's protocol (vs-eve-host.c), from Python through ctypes on the same SharedMemory.
    if os.environ.get("VS_MESH_MMAP") == "1":
        have = shmem.data_len()
        want = side["mem_maximum"] * 65536
        if have < want:
            shmem.grow((want - have) // 65536)
        base_addr = ctypes.addressof(shmem.data_ptr().contents)
        DOORBELL = 0x7FFF0000
        libc = ctypes.CDLL(None, use_errno=True)
        libc.mmap.restype = ctypes.c_void_p
        libc.mmap.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_long]
        PROT_RW = 3
        # The mmap flag values are the HOST KERNEL's, not the protocol's. The literals in the
        # else branch are Linux's. Darwin (macOS) differs in exactly two: MAP_ANON is 0x1000
        # (Linux's 0x20 is MAP_RENAME there) and MAP_POPULATE does not exist — 0x8000 there
        # makes the file map fail with ENOMEM (measured on a Mac, 2026-11-13: every MAP-RANGE
        # died at its first call while the identical invocation ran clean on Linux). Darwin
        # population is the POPULATE=0 mode — pages fault in on the worker's own thread — a
        # first-class measured configuration of this doorbell (see the note below).
        if sys.platform == "darwin":
            MAP_PRIVATE, MAP_FIXED, MAP_ANON, MAP_POPULATE = 0x02, 0x10, 0x1000, 0
        else:
            MAP_PRIVATE, MAP_FIXED, MAP_ANON, MAP_POPULATE = 0x02, 0x10, 0x20, 0x8000
        try:
            HOST_PAGE = os.sysconf("SC_PAGE_SIZE")
        except (ValueError, OSError, AttributeError):
            HOST_PAGE = 4096
        # VS_MESH_MMAP_POPULATE=0: no MAP_POPULATE — the pages fault in on the worker's own thread, in parallel across
        # workers, instead of being populated by this one thread while the worker waits (MEASURED at 1B rows, 4w: the
        # populate of 1,676 8 MiB blocks serialized through the doorbell left each worker ~3 s off CPU)
        if os.environ.get("VS_MESH_MMAP_POPULATE") == "0":
            MAP_POPULATE = 0
        fds = {}

        def cell32(off):
            return ctypes.c_int32.from_address(base_addr + DOORBELL + off)

        def cell64(off):
            return ctypes.c_int64.from_address(base_addr + DOORBELL + off)

        def mapfail(where, at, len_, flags_, fd_, off_, err):
            # A failed host call is reported with its full shape, always: the errno alone
            # ("map-range errno 12") does not say which call, which flags, or how much was
            # asked for — and those are what separate a flags bug from a limits bug.
            sys.stderr.write(f"vs-mesh: MAP-RANGE FAIL {where} addr={at:#x} len={len_} flags={flags_:#x} fd={fd_} off={off_} errno={err} ({os.strerror(err)})\n")

        def serve(op):
            addr = cell32(8).value & 0xFFFFFFFF
            length = cell64(16).value
            if os.environ.get("VS_MESH_MMAP_DEBUG") == "1":
                sys.stderr.write(f"vs-mesh: doorbell op={op} addr={addr:#x} len={length} off={cell64(24).value} pathlen={cell32(48).value}\n")
            if op == 4:
                r = libc.mmap(base_addr + addr, length, PROT_RW, MAP_PRIVATE | MAP_FIXED | MAP_ANON, -1, 0)
                if r == ctypes.c_void_p(-1).value:
                    e = ctypes.get_errno()
                    mapfail("unmap-anon", base_addr + addr, length, MAP_PRIVATE | MAP_FIXED | MAP_ANON, -1, 0, e)
                    return e, 0
                return 0, 0
            off = cell64(24).value
            n = cell32(48).value
            path = ctypes.string_at(base_addr + DOORBELL + 64, n).decode()
            if path not in fds:
                try:
                    fds[path] = os.open(path, os.O_RDONLY)
                except OSError as e:
                    sys.stderr.write(f"vs-mesh: MAP-RANGE OPEN FAIL path={path!r} errno={e.errno} ({e.strerror})\n")
                    return e.errno, 0
            fd = fds[path]
            size = os.fstat(fd).st_size
            file_len = 0
            if off < size:
                file_len = min(length, (size - off + 4095) & ~4095)
                if off % HOST_PAGE:
                    # The doorbell contract is 4 KiB alignment for off; a host whose page is
                    # larger (Darwin on Apple Silicon: 16 KiB) refuses such an mmap with
                    # EINVAL — measured: bench_mmap's row-start maps (len 8192 at a 4 KiB-only
                    # aligned offset) died on every multi-worker run while off=0 maps passed.
                    # Serve the range by copying the file's bytes into the window instead;
                    # op 10's consumers read bytes, and the bytes are identical. On a 4 KiB-page
                    # host the contract offsets are always aligned and this never runs.
                    data = os.pread(fd, file_len, off)
                    ctypes.memmove(base_addr + addr, data, len(data))
                    if len(data) < file_len: # the rounded tail past EOF reads as zeros, as a map would show
                        ctypes.memset(base_addr + addr + len(data), 0, file_len - len(data))
                    if not serve.copy_noted:
                        serve.copy_noted = True
                        sys.stderr.write(f"vs-mesh: MAP-RANGE via copy (off={off} not {HOST_PAGE}-aligned; pread into the window) — later ones silent\n")
                else:
                    r = libc.mmap(base_addr + addr, file_len, PROT_RW, MAP_PRIVATE | MAP_FIXED | MAP_POPULATE, fd, off)
                    if r == ctypes.c_void_p(-1).value:
                        e = ctypes.get_errno()
                        mapfail("file", base_addr + addr, file_len, MAP_PRIVATE | MAP_FIXED | MAP_POPULATE, fd, off, e)
                        return e, size
            if file_len < length:
                r = libc.mmap(base_addr + addr + file_len, length - file_len, PROT_RW, MAP_PRIVATE | MAP_FIXED | MAP_ANON, -1, 0)
                if r == ctypes.c_void_p(-1).value:
                    e = ctypes.get_errno()
                    mapfail("tail-anon", base_addr + addr + file_len, length - file_len, MAP_PRIVATE | MAP_FIXED | MAP_ANON, -1, 0, e)
                    return e, size
            return 0, size

        serve.copy_noted = False

        def doorbell():
            state = cell32(0)
            while True:
                if state.value == 1:
                    try:
                        err, size = serve(cell32(4).value)
                    except Exception as e:   # a protocol error is answered, never swallowed
                        sys.stderr.write(f"vs-mesh: doorbell: {type(e).__name__}: {e}\n")
                        err, size = 95, 0   # ENOTSUP
                    cell32(32).value = err
                    cell64(40).value = size
                    cell32(0).value = 2
                else:
                    time.sleep(0.0001)

        cell32(52).value = 1
        os.environ["VS_EVE_DOORBELL"] = str(DOORBELL)
        threading.Thread(target=doorbell, daemon=True).start()

    # boot.vs enc-policy! reads the environ only when it fits its staging block (boot.vs:13769: <= 508 entries,
    # <= 4080 B of "K=V\0" strings); every instance inherits this process's environment (Inst: inherit_env), so a
    # larger one makes boot read none of its switches (VS_SLAB_ENCRYPT, VS_EVE_DOORBELL, VS_CACHE_PATH,
    # VS_TALLY_FLUSH[_T], VS_EEK, VS_TALLY_STATS, VS_U1_OFF) and run every default, silently. Said here, on stderr
    # (stdout stays the program's), when any kernel switch is set; the program still sees its whole environment
    env_sz = sum(len(os.fsencode(k)) + len(os.fsencode(v)) + 2 for k, v in os.environ.items())
    env_sw = sorted(k for k in os.environ if k.startswith("VS_") and not k.startswith("VS_MESH_"))
    if env_sw and (env_sz > 4080 or len(os.environ) > 508):
        say(f"warning: the guest environment is {env_sz} B in {len(os.environ)} entries, over boot's staging cap "
            f"(4080 B, 508 entries): the kernel reads none of {', '.join(env_sw)}; run under a smaller environment "
            f"(env -i, or bench/1brc/matrix.py's minimal one)")

    ready = threading.Barrier(nworkers + 1)
    go = threading.Barrier(nworkers + 1)
    done = []                      # workers that returned from vs_worker_loop cleanly
    cpu = {}                       # thread id -> its CPU seconds (time.thread_time at its end), VS_MESH_STATS
    t0 = time.time()
    threading.stack_size(THREAD_STACK)

    def worker(w):
        wid = w + 1
        try:
            inst = Inst(engine, module, shmem, prog_args)
            inst.stamp(wid, side, no_alloc)
        except Exception as e:     # instantiation or stamping failed: the run cannot proceed
            die(1, f"worker {wid}: cannot start: {trap_text(e)}")
        try:
            ready.wait()
            go.wait()
        except threading.BrokenBarrierError:
            return
        try:
            st = inst.call("vs_worker_loop", tcb_base, w)
        except Trap as e:
            die(134, f"worker {wid} trapped: {trap_text(e)}")
        except ExitTrap as e:
            die(e.code or 1, f"worker {wid} called proc_exit({e.code})")
        except Exception as e:
            die(1, f"worker {wid} failed: {type(e).__name__}: {trap_text(e)}")
        if st:
            die(1, f"worker {wid}: the globals image main published does not match this module "
                   f"(vs_worker_loop status {st}); the module and its sidecar are out of step")
        cpu[wid] = time.thread_time()
        done.append(wid)

    sys.stderr.write("TPROF b389 %.1f\n" % ((_T.time()-_t0)*1000))
    threads = [threading.Thread(target=worker, args=(w,), daemon=True) for w in range(nworkers)]
    for t in threads:
        t.start()

    result = {"rc": 0}

    def run_main():
        try:
            main_inst = Inst(engine, module, shmem, prog_args)
        except Exception as e:
            die(1, f"main: cannot start: {trap_text(e)}")
        try:
            ready.wait()
            main_inst.call("vs_thread_init", nworkers)
            if os.environ.get("VS_MESH_ALLOC_TRACE") == "1":
                # perf-1brc-revive (2026-10-24): arm the kernel's alloc-trace ring (alloc.vs W7DBG, host-seeded flag at
                # header cell 53312; default-inert, allocates nothing, same memory layout) so the stats line can report
                # the allocator's event count (cell 53316: every bitmap/coalesc alloc and free, every region claim)
                ctypes.c_uint32.from_address(base_addr + 53312).value = 1
            if os.environ.get("VS_MESH_TALLY_STATS") == "1":
                # 1BRC Unit 1 T1 item 7 (bench/runs-2026-11-05/b1/PLANS.md Area 3): arm the tally's observation-only
                # counters (header cell 800, tally.vs TALLY_STATS_ARM_OFF; tally_stats_arm's word) before _start, so
                # holds..flushes and the private free's share of freed count for the whole run. Unarmed they stay 0.
                # The kernel's own switch, VS_TALLY_STATS=1 (boot.vs switch-env!), only ever sets the cell, never
                # clears it, so this arm survives the boot
                ctypes.c_int32.from_address(base_addr + 800).value = 1
            go.wait()
        except threading.BrokenBarrierError:
            die(1, "a worker failed to start")
        try:
            sys.stderr.write("TPROF b419 %.1f\n" % ((_T.time()-_t0)*1000))
            main_inst.call("_start")
            sys.stderr.write("TPROF a419 %.1f\n" % ((_T.time()-_t0)*1000))
        except ExitTrap as e:
            result["rc"] = e.code
        except Trap as e:
            say(f"crash: main trapped: {trap_text(e)}")
            result["rc"] = 134
        except Exception as e:
            say(f"crash: main failed: {type(e).__name__}: {trap_text(e)}")
            result["rc"] = 1
        # the exit: the flag and the wake-ups, from main's own instance (a trap in _start leaves it callable; the flag
        # alone, written below, is the fallback)
        cpu[0] = time.thread_time()
        try:
            main_inst.call("vs_mesh_shutdown")
        except Exception:
            ctypes.c_uint32.from_address(base_addr + tcb_base + 4).value = 1

    mt = threading.Thread(target=run_main)
    mt.start()
    mt.join()
    deadline = time.time() + GRACE_S
    for t in threads:
        t.join(max(0.0, deadline - time.time()))
    if os.environ.get("VS_MESH_STATS") == "1":
        # one line: wall, each thread's CPU, and the write window's clock (slab header 53320, i64, +65536 a store) as
        # a count of bumps -- mesh.mjs prints the same line (L05 C17's measurement)
        clock = ctypes.c_int64.from_address(base_addr + 53320).value // 65536
        # u1off=: header cell 972, THE SPIKE's U1_OFF mask as boot.vs enc-policy! wrote it (lazy 1 · flushgate 2 ·
        # handover 4 · logstage 8 · derive 16; header-map.vs row 972) — always printed, so a leave-one-out cell shows
        # the mode it ran, not the one it was labelled with (bench/1brc/matrix.py checks it against the request). On a
        # kernel before the spike the cell is not U1_OFF and the number means nothing
        u1off = ctypes.c_uint32.from_address(base_addr + 972).value
        say(f"stats host=wasmtime wall_ms={int((time.time() - t0) * 1000)} workers={nworkers} clock_bumps={clock} "
            + " ".join(f"cpu_ms[{i}]={int(cpu[i] * 1000)}" for i in sorted(cpu)) + f" u1off={u1off}")
        if os.environ.get("VS_MESH_TALLY_STATS") == "1":
            # perf-1brc (2026-10-25): the tally's process-wide counters, header cells 816..860 (tally.vs TALLY_CNT_*):
            # a counted block freed by another path (forgot) or a hold of a freed block (unheld) names a hold the tally lost.
            # holds, drops, zeros, taken, published, forgot, flushes and the private free's share of freed count only
            # while cell 800 is armed (armed above, before _start); armed= says which
            names =["holds", "drops", "zeros", "taken", "freed", "ovf", "unheld", "lostfree", "unknown", "published",
                     "forgot", "flushes"]
            say(f"tally armed={ctypes.c_uint32.from_address(base_addr + 800).value} " + " ".join(f"{n}={ctypes.c_uint32.from_address(base_addr + 816 + 4 * i).value}"
                                    for i, n in enumerate(names)))
            unk = ctypes.c_uint32.from_address(base_addr + 848).value
            for k in range(min(unk, 64)):
                a = base_addr + 53328 + 16 * k
                w = [ctypes.c_uint32.from_address(a + 4 * j).value for j in range(4)]
                lo = w[1].to_bytes(4, "little")
                say(f"tally-unknown {k}: off={w[0]} word0=0x{w[1]:08x} ({lo!r}) word256=0x{w[2]:08x} class={w[3]}")
        if os.environ.get("VS_MESH_ALLOC_TRACE") == "1":
            # the ring's monotonic event counter (allocs + frees + region claims, process-wide), the region counter
            # (header cell 0) and the site mix of the ring's last 760 records (site 1 bitmap alloc, 2 coalesc alloc,
            # 3 bitmap free, 4 coalesc free, 5 claim_region, 6 rq_push, 7/8 rejected frees)
            seq = ctypes.c_uint32.from_address(base_addr + 53316).value
            regions = ctypes.c_uint32.from_address(base_addr + 0).value
            sites = {}
            for k in range(min(seq, 760)):
                s = ctypes.c_uint32.from_address(base_addr + 53328 + 16 * k + 8).value
                sites[s] = sites.get(s, 0) + 1
            say(f"alloc_trace host=wasmtime alloc_events={seq} regions={regions} mem_bytes={shmem.data_len()} "
                f"ring_sites={','.join(f'{s}:{n}' for s, n in sorted(sites.items()))}")
    sys.stdout.flush()
    sys.stderr.flush()
    sys.stderr.write("TPROF b482 %.1f\n" % ((_T.time()-_t0)*1000))
    os._exit(result["rc"])


if __name__ == "__main__":
    main()
