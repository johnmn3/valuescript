"""vs_wt — wasmtime's C API as the mesh host calls it, bound directly.

The published `wasmtime` package is a wheel of the engine's prebuilt C library plus a Python layer over all of it.
Importing that layer costs more than everything else the host does before the program runs (MEASURED 2026-11-15,
Python 3.13, wasmtime 45.0.0, best of 12: `python3 -c pass` 11.7 ms, `python3 -c 'import wasmtime'` 53.2 ms; `import
ctypes` alone 5.2 ms, loading the library 1.5 ms). This module binds the library file that wheel ships — the same
engine, no build — and only the calls the host makes, under the names and shapes of the package's own classes, so
vs_mesh_host reads the same against either.

It binds ONE version. The signatures and struct layouts below are 45.0.0's, read from that wheel's own generated
bindings (wasmtime/_bindings.py); `load()` answers False unless the library sits in a `wasmtime` package directory
with `wasmtime-45.0.0.dist-info` beside it, and the host then imports the package itself, as before. It is on by
default on Linux, where it was measured and run; elsewhere VS_MESH_DIRECT=1 asks for it. VS_MESH_DIRECT=0 turns it off.

Nothing here is freed: the host ends in os._exit, and every handle lives as long as the process.

Python 3 standard library; POSIX.
"""
import ctypes
import os
import sys
from ctypes import (POINTER, Structure, Union, byref, c_bool, c_char_p, c_double, c_float, c_int, c_int32, c_int64,
                    c_size_t, c_uint8, c_uint64, c_void_p)

VERSION = "45.0.0"                   # the wheel scripts/ensure-wasm-toolchain pins
P = c_void_p                         # every C handle is an opaque pointer here

_lib = None


class WasmtimeError(Exception):
    """a host-level error of the engine (a module that does not load, a call with the wrong shape)"""


class ExitTrap(WasmtimeError):
    """the program left through WASI's proc_exit; `code` is its exit code"""
    code = 0


class Trap(Exception):
    """a wasm trap; str() is the engine's whole message, backtrace included"""


class _Func(Structure):              # wasmtime_func_t, 16 B
    _fields_ = [("store_id", c_uint64), ("private", c_void_p)]


class _Instance(Structure):          # wasmtime_instance_t, 16 B
    _fields_ = [("store_id", c_uint64), ("private", c_size_t)]


class _ExternU(Union):               # wasmtime_extern_union_t, 24 B: its largest members are three words
    _fields_ = [("func", _Func), ("sharedmemory", c_void_p), ("words", c_uint64 * 3)]


class _Extern(Structure):            # wasmtime_extern_t, 32 B
    _fields_ = [("kind", c_uint8), ("of", _ExternU)]


class _ValU(Union):                  # wasmtime_valunion_t, 24 B (the reference members are three words)
    _fields_ = [("i32", c_int32), ("i64", c_int64), ("f32", c_float), ("f64", c_double), ("words", c_uint64 * 3)]


class _Val(Structure):               # wasmtime_val_t, 32 B
    _fields_ = [("kind", c_uint8), ("of", _ValU)]


class _Vec(Structure):               # wasm_byte_vec_t and every other wasm_*_vec_t: a size and a pointer
    _fields_ = [("size", c_size_t), ("data", c_void_p)]


EXTERN_FUNC, EXTERN_SHAREDMEMORY = 0, 4
I32, I64 = 0, 1                      # wasm_valkind_t and wasmtime_valkind_t agree on the integers
# wasmtime_func_callback_t: (env, caller, args, nargs, results, nresults) -> a trap, or NULL
_HOSTFN = ctypes.CFUNCTYPE(c_void_p, c_void_p, c_void_p, POINTER(_Val), c_size_t, POINTER(_Val), c_size_t)
_hostfns = []                        # the callbacks a linker was given: kept for the life of the process


def _site_dirs():
    """where Python would look for the package, without running `site` (the host is started with -S when its
    launcher knows to): sys.path as it stands, then the site and user-site directories of this interpreter — and of
    the venv its executable sits in, which before Python 3.11 only `site` works out (MEASURED 2026-11-15, 3.9.25 in a
    venv under -S: sys.prefix is the base interpreter's)"""
    out = [d for d in sys.path if d]
    ver = "python%d.%d" % sys.version_info[:2]
    venv = os.path.dirname(os.path.dirname(sys.executable or ""))
    for pre in (venv, sys.prefix, sys.base_prefix, sys.exec_prefix):
        if not pre:
            continue
        for sub in ("lib", "lib64"):
            out.append(os.path.join(pre, sub, ver, "site-packages"))
            out.append(os.path.join(pre, sub, ver, "dist-packages"))
        out.append(os.path.join(pre, "lib", "python3", "dist-packages"))
    base = os.environ.get("PYTHONUSERBASE") or os.path.join(os.path.expanduser("~"), ".local")
    out.append(os.path.join(base, "lib", ver, "site-packages"))
    out.append(os.path.join(os.path.expanduser("~"), "Library", "Python", "%d.%d" % sys.version_info[:2], "lib",
                            "python", "site-packages"))
    return out


def find():
    """the pinned library's path, or None"""
    if sys.platform == "linux":
        name = "_libwasmtime.so"
    elif sys.platform == "darwin":
        name = "_libwasmtime.dylib"
    else:
        return None
    mach = os.uname().machine
    if mach == "arm64":
        mach = "aarch64"
    if mach not in ("x86_64", "aarch64") or sys.maxsize <= 2 ** 32:
        return None
    seen = set()
    for d in _site_dirs():
        if d in seen:
            continue
        seen.add(d)
        lib = os.path.join(d, "wasmtime", sys.platform + "-" + mach, name)
        if os.path.isfile(lib) and os.path.isdir(os.path.join(d, "wasmtime-" + VERSION + ".dist-info")):
            return lib
    return None


def load():
    """bind the library; False when it is not the pinned one, not found, or asked off"""
    global _lib
    if _lib is not None:
        return True
    want = os.environ.get("VS_MESH_DIRECT")
    if want == "0" or (sys.platform != "linux" and want != "1"):
        return False
    if ctypes.sizeof(_Extern) != 32 or ctypes.sizeof(_Val) != 32 or ctypes.sizeof(_ExternU) != 24:
        return False
    path = find()
    if path is None:
        return False
    try:
        lib = ctypes.CDLL(path)      # CDLL: every call releases the GIL, so each thread's wasm runs in parallel
        _bind(lib)
    except (OSError, AttributeError):
        return False
    _lib = lib
    return True


def _bind(lib):
    g = globals()

    def f(name, res, *args):
        fn = getattr(lib, name)
        fn.restype = res
        fn.argtypes = args
        g["_" + name] = fn

    f("wasm_config_new", P)
    f("wasmtime_config_wasm_threads_set", None, P, c_bool)
    f("wasmtime_config_wasm_exceptions_set", None, P, c_bool)
    f("wasmtime_config_shared_memory_set", None, P, c_bool)
    f("wasmtime_config_max_wasm_stack_set", None, P, c_size_t)
    f("wasmtime_config_async_stack_size_set", None, P, c_size_t)
    f("wasmtime_config_cache_config_load", P, P, c_char_p)
    f("wasmtime_config_cranelift_opt_level_set", None, P, c_uint8)
    f("wasmtime_config_profiler_set", None, P, c_uint8)
    f("wasm_engine_new_with_config", P, P)
    f("wasmtime_module_new", P, P, c_char_p, c_size_t, POINTER(P))
    f("wasmtime_module_deserialize_file", P, P, c_char_p, POINTER(P))
    f("wasmtime_module_serialize", P, P, POINTER(_Vec))
    f("wasm_byte_vec_delete", None, POINTER(_Vec))
    f("wasmtime_memorytype_new", P, c_uint64, c_bool, c_uint64, c_bool, c_bool, c_uint8, POINTER(P))
    f("wasmtime_sharedmemory_new", P, P, P, POINTER(P))
    f("wasmtime_sharedmemory_data", P, P)
    f("wasmtime_sharedmemory_data_size", c_size_t, P)
    f("wasmtime_sharedmemory_grow", P, P, c_uint64, POINTER(c_uint64))
    f("wasmtime_store_new", P, P, P, P)
    f("wasmtime_store_context", P, P)
    f("wasmtime_context_set_wasi", P, P, P)
    f("wasi_config_new", P)
    f("wasi_config_set_argv", c_bool, P, c_size_t, POINTER(c_char_p))
    f("wasi_config_inherit_env", None, P)
    f("wasi_config_inherit_stdin", None, P)
    f("wasi_config_inherit_stdout", None, P)
    f("wasi_config_inherit_stderr", None, P)
    f("wasi_config_preopen_dir", c_bool, P, c_char_p, c_char_p, c_size_t, c_size_t)
    f("wasmtime_linker_new", P, P)
    f("wasmtime_linker_define_wasi", P, P)
    f("wasmtime_linker_define", P, P, P, c_char_p, c_size_t, c_char_p, c_size_t, POINTER(_Extern))
    f("wasmtime_linker_instantiate", P, P, P, P, POINTER(_Instance), POINTER(P))
    f("wasmtime_instance_export_get", c_bool, P, POINTER(_Instance), c_char_p, c_size_t, POINTER(_Extern))
    f("wasmtime_func_type", P, P, POINTER(_Func))
    f("wasm_functype_params", POINTER(_Vec), P)
    f("wasm_functype_results", POINTER(_Vec), P)
    f("wasm_functype_delete", None, P)
    f("wasm_valtype_kind", c_uint8, P)
    f("wasmtime_func_call", P, P, POINTER(_Func), POINTER(_Val), c_size_t, POINTER(_Val), c_size_t, POINTER(P))
    f("wasmtime_linker_allow_shadowing", None, P, c_bool)
    f("wasmtime_linker_define_func", P, P, c_char_p, c_size_t, c_char_p, c_size_t, P, _HOSTFN, P, P)
    f("wasmtime_caller_context", P, P)
    f("wasmtime_trap_new", P, c_char_p, c_size_t)
    f("wasm_valtype_new", P, c_uint8)
    f("wasm_valtype_vec_new", None, POINTER(_Vec), c_size_t, POINTER(P))
    f("wasm_functype_new", P, POINTER(_Vec), POINTER(_Vec))
    f("wasmtime_wat2wasm", P, c_char_p, c_size_t, POINTER(_Vec))
    f("wasmtime_error_message", None, P, POINTER(_Vec))
    f("wasmtime_error_exit_status", c_bool, P, POINTER(c_int))
    f("wasmtime_error_delete", None, P)
    f("wasm_trap_message", None, P, POINTER(_Vec))
    f("wasm_trap_delete", None, P)


def _text(vec, drop):
    n = vec.size - drop
    s = ctypes.string_at(vec.data, n).decode("utf-8", "replace") if n > 0 else ""
    _wasm_byte_vec_delete(byref(vec))
    return s


def _error(err):
    """the exception of a wasmtime_error_t* (owned, deleted here): ExitTrap when it is a proc_exit"""
    code = c_int(0)
    left = _wasmtime_error_exit_status(err, byref(code))
    vec = _Vec()
    _wasmtime_error_message(err, byref(vec))
    msg = _text(vec, 0)
    _wasmtime_error_delete(err)
    if left:
        e = ExitTrap(msg)
        e.code = code.value
        return e
    return WasmtimeError(msg)


def _trap(t):
    """the exception of a wasm_trap_t* (owned, deleted here); the message carries a trailing NUL"""
    vec = _Vec()
    _wasm_trap_message(t, byref(vec))
    msg = _text(vec, 1)
    _wasm_trap_delete(t)
    return Trap(msg)


def _check(err):
    if err:
        raise _error(err)


def _setter(fn):
    return property(fset=fn)


class Config:
    def __init__(self):
        self._p = _wasm_config_new()

    @_setter
    def wasm_threads(self, on):
        _wasmtime_config_wasm_threads_set(self._p, on)

    @_setter
    def wasm_exceptions(self, on):
        _wasmtime_config_wasm_exceptions_set(self._p, on)

    @_setter
    def shared_memory(self, on):
        _wasmtime_config_shared_memory_set(self._p, on)

    @_setter
    def max_wasm_stack(self, size):
        _wasmtime_config_max_wasm_stack_set(self._p, size)

    @_setter
    def async_stack_size(self, size):
        _wasmtime_config_async_stack_size_set(self._p, size)

    @_setter
    def cache(self, on):
        if on is not True:
            raise WasmtimeError("caching cannot be explicitly disabled")
        _check(_wasmtime_config_cache_config_load(self._p, None))

    @_setter
    def cranelift_opt_level(self, level):
        try:
            _wasmtime_config_cranelift_opt_level_set(self._p, ("none", "speed", "speed_and_size").index(level))
        except ValueError:
            raise WasmtimeError("unknown opt level: " + str(level))

    @_setter
    def profiler(self, name):
        try:
            _wasmtime_config_profiler_set(self._p, ("none", "jitdump", "vtune", "perfmap").index(name))
        except ValueError:
            raise WasmtimeError("unknown profiler: " + str(name))


class Engine:
    def __init__(self, config):
        p, config._p = config._p, None          # the engine takes the config
        self._p = _wasm_engine_new_with_config(p)
        if not self._p:
            raise WasmtimeError("the engine refused its configuration")


class ValType:
    """the two kinds the host's own functions take and answer, by the package's names"""
    @staticmethod
    def i32():
        return I32

    @staticmethod
    def i64():
        return I64


class FuncType:
    def __init__(self, params, results):
        vecs = []
        for kinds in (params, results):
            vec = _Vec()
            arr = (P * len(kinds))(*[_wasm_valtype_new(k) for k in kinds])
            _wasm_valtype_vec_new(byref(vec), len(kinds), arr)
            vecs.append(vec)
        self._p = _wasm_functype_new(byref(vecs[0]), byref(vecs[1]))     # it takes both vectors
        self.results = len(results)


class Caller:
    """the store a host function was called from: every call that takes a store takes this"""
    def __init__(self, ptr):
        self._ctx = _wasmtime_caller_context(ptr)


class Module:
    def __init__(self, engine, wasm):
        if isinstance(wasm, str):               # the text format, as the package's Module takes it
            text, vec = wasm.encode(), _Vec()
            _check(_wasmtime_wat2wasm(text, len(text), byref(vec)))
            wasm = ctypes.string_at(vec.data, vec.size)
            _wasm_byte_vec_delete(byref(vec))
        p = P()
        _check(_wasmtime_module_new(engine._p, wasm, len(wasm), byref(p)))
        self._p = p.value
        self._sigs = {}                         # export name -> its (parameter kinds, result kinds)

    @classmethod
    def deserialize_file(cls, engine, path):
        p = P()
        _check(_wasmtime_module_deserialize_file(engine._p, os.fsencode(path), byref(p)))
        m = cls.__new__(cls)
        m._p = p.value
        m._sigs = {}
        return m

    def serialize(self):
        vec = _Vec()
        _check(_wasmtime_module_serialize(self._p, byref(vec)))
        data = ctypes.string_at(vec.data, vec.size)
        _wasm_byte_vec_delete(byref(vec))
        return data


class Limits:
    def __init__(self, min, max):
        self.min, self.max = min, max


class MemoryType:
    def __init__(self, limits, shared=False):
        p = P()
        _check(_wasmtime_memorytype_new(limits.min, limits.max is not None, limits.max or 0, False, shared, 16,
                                        byref(p)))
        self._p = p.value


class SharedMemory:
    def __init__(self, engine, ty):
        p = P()
        _check(_wasmtime_sharedmemory_new(engine._p, ty._p, byref(p)))
        self._p = p.value

    def data_len(self):
        return _wasmtime_sharedmemory_data_size(self._p)

    def grow(self, delta):
        prev = c_uint64(0)
        _check(_wasmtime_sharedmemory_grow(self._p, delta, byref(prev)))
        return prev.value

    def base(self):
        """the address of byte 0 (fixed for a shared memory: it is reserved to its maximum)"""
        return _wasmtime_sharedmemory_data(self._p)


class WasiConfig:
    def __init__(self):
        self._p = _wasi_config_new()

    @_setter
    def argv(self, argv):
        arr = (c_char_p * len(argv))(*[os.fsencode(a) for a in argv])
        if not _wasi_config_set_argv(self._p, len(argv), arr):
            raise WasmtimeError("failed to configure argv")

    def inherit_env(self):
        _wasi_config_inherit_env(self._p)

    def inherit_stdin(self):
        _wasi_config_inherit_stdin(self._p)

    def inherit_stdout(self):
        _wasi_config_inherit_stdout(self._p)

    def inherit_stderr(self):
        _wasi_config_inherit_stderr(self._p)

    def preopen_dir(self, path, guest_path):
        # the package's defaults: read and write, for the directory and for its files
        if not _wasi_config_preopen_dir(self._p, os.fsencode(path), os.fsencode(guest_path), 3, 3):
            raise WasmtimeError("failed to add preopen dir")


class Store:
    def __init__(self, engine):
        self._p = _wasmtime_store_new(engine._p, None, None)
        self._ctx = _wasmtime_store_context(self._p)

    def set_wasi(self, wasi):
        p, wasi._p = wasi._p, None              # the store takes the WASI configuration
        _check(_wasmtime_context_set_wasi(self._ctx, p))


class Linker:
    def __init__(self, engine):
        self._p = _wasmtime_linker_new(engine._p)

    def define_wasi(self):
        _check(_wasmtime_linker_define_wasi(self._p))

    @_setter
    def allow_shadowing(self, allow):
        _wasmtime_linker_allow_shadowing(self._p, allow)

    def define_func(self, module, name, ty, func, access_caller=False):
        """a host function of integers answering one i32 (or nothing); an exception in it is the caller's trap"""
        def call(env, caller, args, nargs, results, nresults):
            try:
                vals = [args[i].of.i64 if args[i].kind == I64 else args[i].of.i32 for i in range(nargs)]
                r = func(Caller(caller), *vals) if access_caller else func(*vals)
                if nresults:
                    results[0].kind = I32
                    results[0].of.i32 = r
                return None
            except BaseException as e:          # never out of a callback: the engine is on the stack above it
                msg = ("%s: %s" % (type(e).__name__, e)).encode("utf-8", "replace")
                return _wasmtime_trap_new(msg, len(msg))

        cb = _HOSTFN(call)
        _hostfns.append(cb)
        m, n = module.encode(), name.encode()
        _check(_wasmtime_linker_define_func(self._p, m, len(m), n, len(n), ty._p, cb, None, None))

    def define(self, store, module, name, item):
        """the one kind the host defines: the shared memory"""
        ext = _Extern()
        ext.kind = EXTERN_SHAREDMEMORY
        ext.of.sharedmemory = item._p
        m, n = module.encode(), name.encode()
        _check(_wasmtime_linker_define(self._p, store._ctx, m, len(m), n, len(n), byref(ext)))

    def instantiate(self, store, module):
        raw, trap = _Instance(), P()
        err = _wasmtime_linker_instantiate(self._p, store._ctx, module._p, byref(raw), byref(trap))
        _check(err)
        if trap:
            raise _trap(trap.value)
        return Instance(raw, module)


class Instance:
    def __init__(self, raw, module):
        self._raw, self._module = raw, module

    def exports(self, store):
        return _Exports(self._raw, store, self._module._sigs)


class _Exports:
    def __init__(self, raw, store, sigs):
        self._raw, self._store, self._sigs = raw, store, sigs

    def __getitem__(self, name):
        ext = _Extern()
        n = name.encode()
        if not _wasmtime_instance_export_get(self._store._ctx, byref(self._raw), n, len(n), byref(ext)):
            raise KeyError(name)
        return Func(ext, self._sigs, name) if ext.kind == EXTERN_FUNC else ext


class Func:
    def __init__(self, ext, sigs, name):
        self._func = _Func(ext.of.func.store_id, ext.of.func.private)
        self._sigs, self._name = sigs, name

    def _signature(self, ctx):
        """this export's (parameter kinds, result kinds), asked of the engine once a module: every instance of one
        module exports the same functions"""
        sig = self._sigs.get(self._name)
        if sig is None:
            ty = _wasmtime_func_type(ctx, byref(self._func))
            sig = []
            for vec in (_wasm_functype_params(ty).contents, _wasm_functype_results(ty).contents):
                items = ctypes.cast(vec.data, POINTER(c_void_p))
                sig.append(tuple(_wasm_valtype_kind(items[i]) for i in range(vec.size)))
            _wasm_functype_delete(ty)
            self._sigs[self._name] = sig
        return sig

    def __call__(self, store, *args):
        """call with integers; None for no result, the value for one, a list for more — the package's shapes"""
        ctx = store._ctx
        pk, rk = self._signature(ctx)
        if len(args) != len(pk):
            raise WasmtimeError("%s parameters provided: given %s, expected %s"
                                % ("too many" if len(args) > len(pk) else "too few", len(args), len(pk)))
        params = (_Val * len(pk))()
        for i, a in enumerate(args):
            params[i].kind = pk[i]
            if pk[i] == I32:
                params[i].of.i32 = a
            elif pk[i] == I64:
                params[i].of.i64 = a
            else:
                raise WasmtimeError("the mesh host passes integers only (parameter %d has kind %d)" % (i, pk[i]))
        results = (_Val * len(rk))()
        trap = P()
        err = _wasmtime_func_call(ctx, byref(self._func), params, len(pk), results, len(rk), byref(trap))
        _check(err)
        if trap:
            raise _trap(trap.value)
        out = []
        for i, k in enumerate(rk):
            if k == I32:
                out.append(results[i].of.i32)
            elif k == I64:
                out.append(results[i].of.i64)
            else:
                raise WasmtimeError("the mesh host reads integers only (result %d has kind %d)" % (i, k))
        if not out:
            return None
        return out[0] if len(out) == 1 else out
