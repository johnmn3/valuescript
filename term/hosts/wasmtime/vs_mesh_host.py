"""vs_mesh_host — the body of vs-mesh, the wasmtime mesh host: a thread-transformed VS program on N OS threads over
one shared memory. `vs-mesh`, beside this file, starts it.

    vs-mesh <module.threads.wasm> [--workers N] [--no-alloc-id] [-- program args...]

The module is the output of vs/wasm-threads/transform.py (its sidecar `<module>.tcb.json` is read, never guessed).
The host embeds wasmtime through the prebuilt C library of the published `wasmtime` package (a wheel: no Rust build;
scripts/ensure-wasm-toolchain pins `wasmtime==45.0.0`, the CLI's line) — bound directly by vs_wt.py when that exact
library is installed, through the package's own Python layer otherwise — and does the protocol's steps and nothing
the program means:

  * creates ONE shared memory (the sidecar's initial/maximum pages, grown to hold the TCB) and ONE compiled module;
  * N+1 OS threads, each its own Store and instance over that memory with its own WASI (stdio and environment
    inherited, `/` preopened as `/`, `program` and the arguments after `--` as argv) — wasmtime runs the wasm of every
    thread in parallel (a ctypes call releases the GIL);
  * every worker's instance is stamped with its thread ids (the sidecar's `setters`, the real ones the link exports;
    the transform's own `vs_mesh_set_worker_id`), and its thread waits at GO. The instances are made and stamped one
    after another by main's thread, before any wasm of the program runs: a store goes to the thread that will run it,
    whole. (Made by their own threads, at once, the same five instances took 5-9 ms instead of 1.5: every one of their
    ~60 short calls into the engine hands Python's lock to another thread and waits to get it back. MEASURED
    2026-11-15.)
  * main (thread 0) runs `vs_thread_init(N)` after EVERY instance exists — instantiation re-executes the active data
    segments into the shared memory, the TCB is initialized after the last of them — then `_start`;
  * a worker calls the exported `vs_worker_loop(tcb, id)` and blocks on its own queue. A worker does not replay
    `_start`: it adopts the globals image main publishes at its first spawn (transform.py, WORKER INIT);
  * when main returns (or exits through proc_exit) the host calls `vs_mesh_shutdown`, which sets the flag and wakes
    every parked worker, waits for the workers up to a short grace, and exits with main's code. A worker's status 1 (the
    globals image does not match this module) or trap fails the run at once, named, rc != 0 — a crash is never silent
    and never a hang.

The exit code: main's (proc_exit), 134 for a wasm trap (the CLI's), 1 for a host error or a worker failure.

THE ONE PACKAGE DEFECT the package path works around (wasmtime-py 45.0.0, measured 2026-10-12): handing a
SharedMemory to a Linker raises `TypeError: incompatible types, LP_LP_wasmtime_sharedmemory instance instead of
LP_wasmtime_sharedmemory instance` — `_sharedmemory.py:78` wraps the pointer twice. `_as_extern` below is the one-line
override, until a fixed package is pinned.

THE HOST'S OWN START is part of every run's wall clock, so it is kept small (MEASURED 2026-11-15, an idle 4-core box,
Python 3.13, wasmtime 45.0.0, best of 12; each line is what that step cost before and what it costs now):

  * the engine's Python layer: `import wasmtime` 41 ms -> vs_wt.py's direct binding, `import ctypes` 5 ms and the
    library's load 1.5 ms. VS_MESH_DIRECT=0 takes the package path; it is also the path when the installed library
    is not the pinned one.
  * the compiled module: `Module()` through the engine's compile cache 15-21 ms (it hashes the wasm and unpacks the
    cached code) -> the module's compiled form mapped from a file this host keeps in the user's cache directory
    (`load_module`), under 1 ms. VS_MESH_NO_AOT=1 compiles through the cache every time.
  * the sidecar: `import json` 8 ms -> `parse_sidecar`, the flat object transform.py writes, read here.
  * this file's own bytecode: compiled from source on every run while it was the script, 3.6 ms -> kept by Python
    as an imported module's.
  * `site`: 3.6 ms, and nothing here needs it — a launcher that starts the host with `python3 -S` saves it.

THE DIRECT READ (direct_read_define, below) is the other cost that was the host's: the engine's WASI answers a read
into a shared memory 64 KiB at a time, each through its blocking pool, so a file the program opened to read is read by
this host, straight into the program's memory. VS_MESH_DIRECT_READ=0 hands every read to the engine, as before.

VS_MESH_TIMES=1 prints one line on stderr at the end with each step's milliseconds; when the launcher puts its own
clock in VS_MESH_T0 (epoch seconds, bash's $EPOCHREALTIME), the line starts from there, so the interpreter's start
is on it too.

Python 3 standard library; the `wasmtime` package's library (or the package); POSIX.
"""
import time

T_PY = time.time()                   # the interpreter is up and this module is being loaded

import _thread                       # noqa: E402
import ctypes                        # noqa: E402
import os                            # noqa: E402
import sys                           # noqa: E402

import vs_wt                         # noqa: E402

DIRECT = vs_wt.load()
if DIRECT:
    from vs_wt import (Config, Engine, ExitTrap, FuncType, Limits, Linker, MemoryType, Module, SharedMemory, Store,
                       Trap, ValType, WasiConfig, WasmtimeError)

    def async_stack(cfg, size):
        cfg.async_stack_size = size

    def mem_base(shmem):
        return shmem.base()

    def store_key(store):
        return store._ctx
else:
    try:
        try:
            import wasmtime
        except ImportError:
            if "site" in sys.modules:
                raise
            import site              # started with -S: the package lives where `site` would have put the path
            site.main()
            import wasmtime
        from wasmtime import (Config, Engine, ExitTrap, FuncType, Limits, Linker, MemoryType, Module, SharedMemory,
                              Store, Trap, ValType, WasiConfig, WasmtimeError)
        from wasmtime import _ffi as ffi
    except ImportError as e:   # the package is the host's engine; say how to get it
        sys.stderr.write(f"vs-mesh: the `wasmtime` package is not importable ({e}); install it with "
                         f"`pip install wasmtime==45.0.0` (vs/scripts/ensure-wasm-toolchain)\n")
        sys.exit(1)

    def _as_extern(self):
        union = ffi.wasmtime_extern_union(sharedmemory=self.ptr())
        return ffi.wasmtime_extern_t(ffi.WASMTIME_EXTERN_SHAREDMEMORY, union)

    SharedMemory._as_extern = _as_extern

    def async_stack(cfg, size):
        # the package has no setter for it
        ffi.wasmtime_config_async_stack_size_set(cfg.ptr(), size)

    def mem_base(shmem):
        return ctypes.addressof(shmem.data_ptr().contents)

    def store_key(store):
        return ctypes.cast(store._context(), ctypes.c_void_p).value

T_BOUND = time.time()

WASM_STACK = 64 * 1024 * 1024        # the CLI's -W max-wasm-stack
THREAD_STACK = 128 * 1024 * 1024     # native stack per OS thread (wasm runs on it); virtual until touched
GRACE_S = 2.0                        # how long main's exit waits for workers before the process ends them
AOT_ENGINE = "wasmtime-45.0.0"       # the engine a kept compiled form was made by (scripts/ensure-wasm-toolchain's pin)
AOT_SETTLE_S = 2.0                   # a module younger than this is not kept in compiled form (see aot_path)
AOT_OLD_S = 30 * 86400.0             # a kept compiled form nobody has read for this long is removed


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


def parse_sidecar(text):
    """the sidecar as transform.py writes it: one flat JSON object whose values are integers, true/false/null,
    plain strings, or lists of those. Anything else (a nested object, a float, an escape) raises ValueError, and
    load_sidecar hands the text to `json` — this reader exists because importing `json` costs 8 ms a run"""
    n = len(text)

    def ws(i):
        while i < n and text[i] in " \t\r\n":
            i += 1
        return i

    def scalar(i):
        c = text[i]
        if c == '"':
            j = text.index('"', i + 1)
            if "\\" in text[i + 1:j]:
                raise ValueError("escape")
            return text[i + 1:j], j + 1
        for word, val in (("true", True), ("false", False), ("null", None)):
            if text.startswith(word, i):
                return val, i + len(word)
        j = i + 1 if c == "-" else i
        k = j
        while k < n and "0" <= text[k] <= "9":
            k += 1
        if k == j or (k < n and text[k] in ".eE"):
            raise ValueError("number")
        return int(text[i:k]), k

    def value(i):
        if text[i] != "[":
            return scalar(i)
        i = ws(i + 1)
        out = []
        if text[i] == "]":
            return out, i + 1
        while True:
            v, i = scalar(i)
            out.append(v)
            i = ws(i)
            if text[i] == "]":
                return out, i + 1
            if text[i] != ",":
                raise ValueError("list")
            i = ws(i + 1)

    i = ws(0)
    if i >= n or text[i] != "{":
        raise ValueError("object")
    i = ws(i + 1)
    out = {}
    if text[i] == "}":
        i += 1
    else:
        while True:
            if text[i] != '"':
                raise ValueError("key")
            key, i = scalar(i)
            i = ws(i)
            if text[i] != ":":
                raise ValueError("colon")
            out[key], i = value(ws(i + 1))
            i = ws(i)
            if text[i] == "}":
                i += 1
                break
            if text[i] != ",":
                raise ValueError("comma")
            i = ws(i + 1)
    if ws(i) != n:
        raise ValueError("trailing text")
    return out


def load_sidecar(path):
    side = path + ".tcb.json"
    try:
        with open(side) as f:
            text = f.read()
    except OSError:
        die(1, f"missing TCB sidecar {side}: run vs/wasm-threads/transform.py first (refusing to guess the TCB address)")
    try:
        return parse_sidecar(text)
    except (ValueError, IndexError):
        import json
        return json.loads(text)


WASI = "wasi_snapshot_preview1"
# HANDING A CALL ON. The engine's WASI functions find the memory they write to through the wasm instance that called
# them (its export `memory`), so a host function cannot call one directly: "missing required memory export". Each store
# gets one instance of this module, four functions that each call the engine's own, over the same shared memory.
RELAY = """(module
  (import "env" "memory" (memory 0 65536 shared))
  (import "%(w)s" "path_open" (func $po (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
  (import "%(w)s" "fd_pread" (func $pr (param i32 i32 i32 i64 i32) (result i32)))
  (import "%(w)s" "fd_close" (func $cl (param i32) (result i32)))
  (import "%(w)s" "fd_filestat_get" (func $fs (param i32 i32) (result i32)))
  (export "memory" (memory 0))
  (func (export "path_open") (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)
    local.get 0 local.get 1 local.get 2 local.get 3 local.get 4 local.get 5 local.get 6 local.get 7 local.get 8
    call $po)
  (func (export "fd_pread") (param i32 i32 i32 i64 i32) (result i32)
    local.get 0 local.get 1 local.get 2 local.get 3 local.get 4 call $pr)
  (func (export "fd_close") (param i32) (result i32) local.get 0 call $cl)
  (func (export "fd_filestat_get") (param i32 i32) (result i32) local.get 0 local.get 1 call $fs))
""" % {"w": WASI}


def relay_module(engine):
    """RELAY compiled: mapped from its kept compiled form (the modules' directory, named by the engine and RELAY's
    text), else compiled and kept"""
    kept = None
    if not os.environ.get("VS_MESH_NO_AOT"):
        root = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
        kept = os.path.join(root, "vs-mesh", "relay-%016x.cwasm" % fnv64((AOT_ENGINE + RELAY).encode()))
        try:
            return Module.deserialize_file(engine, kept)
        except Exception:
            pass
    relay = Module(engine, RELAY)
    if kept is not None:
        aot_keep(kept, relay)
    return relay


def direct_read_define(engine, linker, shmem):
    """THE DIRECT READ. The engine's WASI answers a read into a SHARED memory 64 KiB at a time, each through its
    blocking pool: reading m5.txt (68.5 MB) for the row fold was 1,046 pread64 calls of 65,536 bytes and 20,214 futex
    calls, 60 ms of a 204 ms fold (MEASURED 2026-11-15: strace, and the guest profile's `wasi/pread!`). fd_pread asks
    for bytes at an offset and nothing else, so this host answers it itself, one read for each buffer the program
    hands it.

    It answers only what it can show is the same file. path_open is the engine's (handed on, its answer returned
    unchanged); when it opens a path under the preopen `/` with no open flags, the path is remembered against the fd
    the engine gave. The first fd_pread on that fd opens the same path here, read-only, and asks the engine's own
    fd_filestat_get about ITS fd: this host's file is used only if it is a regular file whose size and mtime (to the
    nanosecond) are the engine's — the stamp a program's own file-range trusts — else that fd is the engine's alone
    for good. (The engine's answer needs 64 bytes of the program's memory: the head of the buffer the program just
    handed over to be filled, saved and put back before the read.) Every other call on the fd, and every fd_pread
    this host declines or that fails here, is the engine's. fd_close is handed on and forgets the path. Each store
    has its own fds and its own table of them; nothing here is shared between threads but the relay's module, made
    once at the first call that needs it.

    term/hosts/c/vs-mesh.c does the same, word for word."""
    base = mem_base(shmem)
    i32, i64 = ValType.i32(), ValType.i64()
    made = _thread.allocate_lock()
    shared = {}                      # "linker", "relay": the engine's WASI alone, and RELAY compiled
    stores = {}                      # a store -> [RELAY's four functions bound to it, {the engine's fd: [path, our fd]}]
    if hasattr(os, "preadv"):
        def read_into(fd, addr, n, off):
            return os.preadv(fd, [(ctypes.c_char * n).from_address(addr)], off)
    else:
        def read_into(fd, addr, n, off):
            data = os.pread(fd, n, off)
            ctypes.memmove(addr, data, len(data))
            return len(data)

    def of(caller):
        key = store_key(caller)
        st = stores.get(key)
        if st is None:
            with made:
                if not shared:
                    hand = Linker(engine)
                    hand.define_wasi()
                    hand.definer = Store(engine)
                    hand.define(hand.definer, "env", "memory", shmem)
                    shared["relay"] = relay_module(engine)
                    shared["linker"] = hand
            ex = shared["linker"].instantiate(caller, shared["relay"]).exports(caller)
            st = stores[key] = [{n: ex[n] for n in ("path_open", "fd_pread", "fd_close", "fd_filestat_get")}, {}]
        return st

    def on_path_open(caller, dirfd, dirflags, path, plen, oflags, rights, inheriting, fdflags, out):
        fns, files = of(caller)
        rc = fns["path_open"](caller, dirfd, dirflags, path, plen, oflags, rights, inheriting, fdflags, out)
        path, plen, out, msz = path & 0xFFFFFFFF, plen & 0xFFFFFFFF, out & 0xFFFFFFFF, shmem.data_len()
        # fd 3 is the one preopen, `/`
        if rc == 0 and dirfd == 3 and oflags == 0 and 0 < plen <= 4096 and path + plen <= msz and out + 4 <= msz:
            fd = ctypes.c_int32.from_address(base + out).value
            old = files.pop(fd, None)
            if old is not None and old[1] >= 0:
                os.close(old[1])
            files[fd] = [b"/" + ctypes.string_at(base + path, plen), -1]     # -1: not yet tried; -2: the engine's alone
        return rc

    def shadow_open(fns, caller, fd, ent, buf):
        """open the remembered path here and keep it only if it is the engine's file; buf: 64 bytes of the program's
        memory this may use and must leave as found"""
        ent[1] = -2
        try:
            ours = os.open(ent[0], os.O_RDONLY | getattr(os, "O_CLOEXEC", 0))
        except OSError:
            return
        same = False
        try:
            sb = os.fstat(ours)
            if sb.st_mode & 0o170000 == 0o100000:                            # a regular file
                save = ctypes.string_at(base + buf, 64)
                rc = fns["fd_filestat_get"](caller, fd, buf)
                size = ctypes.c_uint64.from_address(base + buf + 32).value   # filestat: size at 32, mtim at 48 (ns)
                mtim = ctypes.c_uint64.from_address(base + buf + 48).value
                ctypes.memmove(base + buf, save, 64)
                same = rc == 0 and size == sb.st_size and mtim == sb.st_mtime_ns
        except Exception:
            same = False
        if same:
            ent[1] = ours
        else:
            os.close(ours)

    def on_fd_pread(caller, fd, iovs, niov, off, nread):
        fns, files = of(caller)
        ent = files.get(fd)
        iovs_u, niov_u, nread_u, msz = iovs & 0xFFFFFFFF, niov & 0xFFFFFFFF, nread & 0xFFFFFFFF, shmem.data_len()
        if (ent is not None and ent[1] != -2 and 0 < niov_u <= 1024 and off >= 0 and iovs_u + 8 * niov_u <= msz
                and nread_u + 4 <= msz):
            words = (ctypes.c_uint32 * (2 * niov_u)).from_address(base + iovs_u)   # an iovec is (ptr u32, len u32)
            vecs = [(words[2 * i], words[2 * i + 1]) for i in range(niov_u)]
            # every buffer inside the memory, or the call is the engine's to refuse
            if all(p + n <= msz for p, n in vecs) and (ent[1] >= 0 or vecs[0][1] >= 64):
                if ent[1] == -1:
                    shadow_open(fns, caller, fd, ent, vecs[0][0])
                if ent[1] >= 0:
                    total = 0
                    for p, n in vecs:
                        try:
                            got = read_into(ent[1], base + p, n, off + total) if n else 0
                        except OSError:
                            if total:
                                break
                            return fns["fd_pread"](caller, fd, iovs, niov, off, nread)   # the engine names the error
                        total += got
                        if got < n:
                            break
                    ctypes.c_uint32.from_address(base + nread_u).value = total
                    return 0
        return fns["fd_pread"](caller, fd, iovs, niov, off, nread)

    def on_fd_close(caller, fd):
        fns, files = of(caller)
        ent = files.pop(fd, None)
        if ent is not None and ent[1] >= 0:
            os.close(ent[1])
        return fns["fd_close"](caller, fd)

    linker.allow_shadowing = True
    linker.define_func(WASI, "path_open", FuncType([i32, i32, i32, i32, i32, i64, i64, i32, i32], [i32]), on_path_open,
                       access_caller=True)
    linker.define_func(WASI, "fd_pread", FuncType([i32, i32, i32, i64, i32], [i32]), on_fd_pread, access_caller=True)
    linker.define_func(WASI, "fd_close", FuncType([i32], [i32]), on_fd_close, access_caller=True)


def make_linker(engine, shmem):
    """the one linker every instance is made from: WASI, this host's own answers to three of its calls (THE DIRECT
    READ), and the shared memory as `env.memory` (none belongs to a store; the store the engine's `define` asks for is
    kept only so the call has one)"""
    linker = Linker(engine)
    linker.define_wasi()
    if os.environ.get("VS_MESH_DIRECT_READ") != "0":
        direct_read_define(engine, linker, shmem)
    linker.definer = Store(engine)
    linker.define(linker.definer, "env", "memory", shmem)
    return linker


class Inst:
    """one OS thread's store and instance over the shared memory"""

    def __init__(self, engine, module, linker, prog_args):
        self.store = Store(engine)
        wasi = WasiConfig()
        wasi.argv = ["program"] + list(prog_args)
        wasi.inherit_env()
        wasi.inherit_stdin()
        wasi.inherit_stdout()
        wasi.inherit_stderr()
        wasi.preopen_dir("/", "/")
        self.store.set_wasi(wasi)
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


def fnv64(data):
    h = 0xCBF29CE484222325
    for b in data:
        h = ((h ^ b) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return h


def aot_path(path, st):
    """where this module's compiled form is kept, or None when it is not to be: a file in the user's cache directory,
    `<who>-<stamp>.cwasm`. <who> is the module's path with the engine that compiled it and the settings that change
    its code (two engines, or two settings, each keep their own form of one module); <stamp> is the file's device,
    inode, size, mtime and ctime in nanoseconds — what git's index trusts for "unchanged". Like git, the stamp is not
    trusted for a file written a moment ago (two writes inside one timestamp tick carry one stamp), so a module
    younger than AOT_SETTLE_S is compiled through the engine's own cache and not kept here. The file is one this host
    wrote, never one found beside the module: a compiled form is native code, read only from where the engine's own
    compile cache already lives."""
    if os.environ.get("VS_MESH_NO_AOT") or time.time() - max(st.st_mtime, st.st_ctime) < AOT_SETTLE_S:
        return None
    who = b"|".join((os.fsencode(os.path.abspath(path)), AOT_ENGINE.encode(),
                     os.fsencode(os.environ.get("VS_MESH_OPT", "")), os.fsencode(os.environ.get("VS_MESH_PROFILER", ""))))
    stamp = "%d:%d:%d:%d:%d" % (st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns)
    root = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(root, "vs-mesh", "%016x-%016x.cwasm" % (fnv64(who), fnv64(stamp.encode())))


def aot_keep(aot, module):
    """keep `module`'s compiled form at `aot` (written whole, then renamed in), and tidy the directory: this <who>'s
    forms of earlier stamps, a killed run's partial file, and any form nobody has read for AOT_OLD_S"""
    d, base = os.path.split(aot)
    try:
        os.makedirs(d, mode=0o700, exist_ok=True)
        tmp = f"{aot}.{os.getpid()}.tmp"
        with open(tmp, "wb") as f:
            f.write(module.serialize())
        os.replace(tmp, aot)
        now = time.time()
        for name in os.listdir(d):
            if name == base:
                continue
            full = os.path.join(d, name)
            try:
                old = os.stat(full)
                age = now - max(old.st_atime, old.st_mtime)
                if (name.endswith(".tmp") and age > 3600) or (name.endswith(".cwasm") and (name[:17] == base[:17]
                                                                                             or age > AOT_OLD_S)):
                    os.unlink(full)
            except OSError:
                pass
    except Exception:
        pass


def load_module(engine, path, aot):
    """the compiled module and how it was had ("aot", "compiled"): mapped from its kept compiled form when there is
    one for this stamp, else compiled from the wasm (through the engine's compile cache, when main turned it on) and
    kept for the next run. A kept form the engine refuses is compiled over."""
    if aot is not None:
        try:
            return Module.deserialize_file(engine, aot), "aot"
        except Exception:
            pass
    try:
        with open(path, "rb") as f:
            wasm = f.read()
    except OSError as e:
        die(1, f"cannot read {path}: {e}")
    try:
        module = Module(engine, wasm)
    except WasmtimeError as e:
        die(1, f"cannot compile {path}: {trap_text(e)}")
    if aot is not None:
        aot_keep(aot, module)
    return module, "compiled"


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
        st = os.stat(path)
    except OSError as e:
        die(1, f"cannot read {path}: {e}")

    cfg = Config()
    cfg.wasm_threads = True
    cfg.wasm_exceptions = True
    cfg.shared_memory = True
    cfg.max_wasm_stack = WASM_STACK
    # the C API refuses a max_wasm_stack above the async stack size (default 2 MiB)
    async_stack(cfg, WASM_STACK * 2)
    # THE INLINER (vs/scripts/vs-wasm-leg --help) is not set here: D-OPT-3's ruling names the mesh's host, but neither
    # the package's Config nor the C library under it (45.0.0: 50 wasmtime_config_* exports, none for inlining) has a
    # setter, so the line above has no counterpart for it. Named, not worked around;
    # `vs mesh` says so when VS_INLINING=1 asks for it.
    # the engine's compile cache is for the run that compiles: with a kept compiled form on disk the module is mapped
    # from it and the cache is not loaded
    aot = aot_path(path, st)
    if not os.environ.get("VS_MESH_NO_CACHE") and not (aot is not None and os.path.exists(aot)):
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
    t_engine = time.time()
    module, how = load_module(engine, path, aot)
    t_module = time.time()
    shmem = SharedMemory(engine, MemoryType(Limits(side["mem_initial"], side["mem_maximum"]), shared=True))
    need = tcb_base + tcb_size
    have = shmem.data_len()
    if have < need:
        shmem.grow((need - have + 65535) // 65536)
    base_addr = mem_base(shmem)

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
        base_addr = mem_base(shmem)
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
        _thread.start_new_thread(doorbell, ())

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

    # GO, the point every worker waits at: main's thread makes every instance (its own first), stamps the workers',
    # runs vs_thread_init, and opens it; each worker passes through and enters its loop. A thread that cannot get there
    # ends the process (die), so the wait is never left hanging. Plain locks: `threading` is 4 ms of import the host
    # has no other use for.
    go = _thread.allocate_lock()
    main_done = _thread.allocate_lock()
    go.acquire()
    main_done.acquire()
    ended = [_thread.allocate_lock() for _ in range(nworkers)]   # each held until its worker's thread is over
    for gate in ended:
        gate.acquire()
    insts = []                     # main's instance, then worker w's at w + 1
    done = []                      # workers that returned from vs_worker_loop cleanly
    cpu = {}                       # thread id -> its CPU seconds (time.thread_time at its end), VS_MESH_STATS
    marks = {}                     # VS_MESH_TIMES: when the instances stood, when _start returned
    t0 = time.time()
    _thread.stack_size(THREAD_STACK)

    def worker(w):
        wid = w + 1
        go.acquire()
        go.release()
        try:
            st = insts[wid].call("vs_worker_loop", tcb_base, w)
        except Trap as e:
            die(134, f"worker {wid} trapped: {trap_text(e)}")
        except ExitTrap as e:
            die(e.code or 1, f"worker {wid} called proc_exit({e.code})")
        except BaseException as e:
            die(1, f"worker {wid} failed: {type(e).__name__}: {trap_text(e)}")
        if st:
            die(1, f"worker {wid}: the globals image main published does not match this module "
                   f"(vs_worker_loop status {st}); the module and its sidecar are out of step")
        cpu[wid] = time.thread_time()
        done.append(wid)
        ended[w].release()

    for w in range(nworkers):
        _thread.start_new_thread(worker, (w,))

    result = {"rc": 0}

    def run_main():
        try:
            linker = make_linker(engine, shmem)
            main_inst = Inst(engine, module, linker, prog_args)
            insts.append(main_inst)
        except BaseException as e:
            die(1, f"main: cannot start: {trap_text(e)}")
        for w in range(nworkers):
            try:
                inst = Inst(engine, module, linker, prog_args)
                inst.stamp(w + 1, side, no_alloc)
                insts.append(inst)
            except BaseException as e:     # instantiation or stamping failed: the run cannot proceed
                die(1, f"worker {w + 1}: cannot start: {trap_text(e)}")
        try:
            marks["inst"] = time.time()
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
            go.release()
        except BaseException as e:
            die(1, f"main: cannot start the workers: {type(e).__name__}: {trap_text(e)}")
        try:
            main_inst.call("_start")
        except ExitTrap as e:
            result["rc"] = e.code
        except Trap as e:
            say(f"crash: main trapped: {trap_text(e)}")
            result["rc"] = 134
        except BaseException as e:
            say(f"crash: main failed: {type(e).__name__}: {trap_text(e)}")
            result["rc"] = 1
        marks["run"] = time.time()
        # the exit: the flag and the wake-ups, from main's own instance (a trap in _start leaves it callable; the flag
        # alone, written below, is the fallback)
        cpu[0] = time.thread_time()
        try:
            main_inst.call("vs_mesh_shutdown")
        except BaseException:
            ctypes.c_uint32.from_address(base_addr + tcb_base + 4).value = 1
        main_done.release()

    _thread.start_new_thread(run_main, ())
    main_done.acquire()
    deadline = time.time() + GRACE_S
    for gate in ended:
        gate.acquire(True, max(0.0, deadline - time.time()))
    if os.environ.get("VS_MESH_TIMES") == "1":
        # one line: each step of the host in milliseconds, in order. from= is the launcher's clock (VS_MESH_T0) to the
        # interpreter being up, when the launcher gave one; bind= the engine's binding (direct, or the package's
        # import); engine=, module= (aot: mapped from the kept compiled form; compiled: from the wasm), inst= every
        # thread's instance standing, run= vs_thread_init and _start, end= the shutdown and the workers' return
        end = time.time()
        pts = [("bind", T_PY, T_BOUND), ("engine", T_BOUND, t_engine), (f"module[{how}]", t_engine, t_module),
               ("inst", t_module, marks.get("inst", end)), ("run", marks.get("inst", end), marks.get("run", end)),
               ("end", marks.get("run", end), end)]
        try:
            pts.insert(0, ("from", float(os.environ["VS_MESH_T0"]), T_PY))
        except (KeyError, ValueError):
            pass
        say("times " + ("direct" if DIRECT else "package") + f" workers={nworkers} "
            + " ".join(f"{n}={(b - a) * 1000:.1f}" for n, a, b in pts))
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
    os._exit(result["rc"])


if __name__ == "__main__":
    main()
