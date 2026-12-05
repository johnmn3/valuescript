"""sister — the TeaVM sister's embedder on wasmtime, in Python (the wasmtime embedder is Python: vs/CLAUDE.md, "Host
capabilities: named import groups"; no Rust host). It instantiates a TeaVM 0.14 wasm-gc image (multi-bodied/teavm's
fork) under wasmtime 45 with every import supplied from here: the TeaVM runtime's groups (teavm, teavmJso,
teavmDate, teavmMath, teavmConsole, teavmAsync, teavmMemory, wasm:js-string, env.memory), the late-module group
(late) and Eve's (eve.region, eve.journal, eve.body, eve.process). It replaces wasm-gc-runtime.js + the Node workers
(run.mjs, route2-teavm/worker.mjs); a wrapper "supplies imports and moves bytes; it decides nothing a program means".

GC-typed imports cannot be C-API host functions; gcwasm builds the adapter module that gives them wasm bodies
(handles in, handles out). JavaScript values are Python values: None is null, UNDEF undefined, str a string, int /
float a number, list an array. A JSO import that would need a JavaScript engine (createFunction<n> with a @JSBody's
source text) answers only for the bodies listed in JS_BODIES; any other refuses BY NAME, printing the body.

  python3 sister.py <classes.wasm> [--region-mb N] [--snap DIR] [--body EDN] [--turns N] [--held-offers] [-- main args...]

Prints SISTER-HOST lines (phases, times) and relays the image's stdout/stderr."""

import faulthandler
import math
import os
import sys
import time

faulthandler.enable()   # a wasmtime C-API panic aborts the process: the Python stack is printed at the abort

import wasmtime as w

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gcwasm  # noqa: E402
import region as eveheap  # noqa: E402
import late as latehost  # noqa: E402
import sched as schedmod  # noqa: E402


class Undefined:
    def __repr__(self):
        return "undefined"


UNDEF = Undefined()
T0 = time.time()


def say(*xs):
    print("SISTER-HOST +%.1fs" % (time.time() - T0), *xs, flush=True)


class Refusal(Exception):
    pass


def refuse(what):
    print("SISTER-REFUSE " + what, flush=True)
    raise Refusal(what)


class JSFunction:
    """a JavaScript function made from a wasm function ref (defineFunction / defineMethod / createFunction)"""

    def __init__(self, host, fn, this_arg=False, vararg=False, label=""):
        self.host, self.fn, self.this_arg, self.vararg, self.label = host, fn, this_arg, vararg, label
        self.props = {}

    def call(self, this, args):
        xs = ([this] if self.this_arg else []) + list(args)
        return self.host.call_js(self.fn, [None if x is UNDEF else x for x in xs])


def call_raw(store, fn, xs):
    """Call a function ref of the image with JavaScript values (externref arguments). wasmtime-py's Func.__call__
    reads the function's type first, and wasmtime 45's C API PANICS building a type that names a concrete GC type
    (crates/environ/src/types.rs:1264, measured 03:45 ET on the route2 sister image) — so the call is made raw:
    externref arguments, wasmtime_func_call typing them (a mismatch is an error, not a panic), and the result count
    found by asking for one result, then none."""
    from wasmtime import _ffi as ffi
    from wasmtime._value import Val
    import ctypes as ct
    ps = (ffi.wasmtime_val_t * len(xs))()
    for i, x in enumerate(xs):
        ps[i] = Val.externref(x)._new_raw(store)
    last = None
    try:
        for nres in (1, 0):
            rs = (ffi.wasmtime_val_t * max(nres, 1))()
            trap = ct.POINTER(ffi.wasm_trap_t)()
            err = ffi.wasmtime_func_call(store._context(), ct.byref(fn._func), ps, len(xs), rs, nres, ct.byref(trap))
            if err:
                last = w.WasmtimeError._from_ptr(err)
                if "results" in str(last) or "result" in str(last):
                    continue
                raise last
            if trap:
                raise w.Trap._from_ptr(trap)
            return Val._from_raw(store, rs[0]).value if nres else None
        raise last
    finally:
        for i in range(len(xs)):
            ffi.wasmtime_val_unroot(ct.byref(ps[i]))


class JSClass:
    def __init__(self, name, parent, ctor):
        self.name, self.parent, self.ctor = name, parent, ctor
        self.proto = {}
        self.statics = {}


class JSObject:
    def __init__(self, cls=None, java=None):
        self.cls, self.java, self.props = cls, java, {}


def js_get(o, k):
    if isinstance(o, list):
        if k == "length":
            return len(o)
        try:
            i = int(k)
            return o[i] if 0 <= i < len(o) else UNDEF
        except (TypeError, ValueError):
            return UNDEF
    if isinstance(o, str):
        if k == "length":
            return len(o)
        return UNDEF
    if isinstance(o, dict):
        return o.get(k, UNDEF)
    if isinstance(o, JSObject):
        if k in o.props:
            return o.props[k]
        c = o.cls
        while c is not None:
            if k in c.proto:
                return c.proto[k]
            c = c.parent
        return UNDEF
    if isinstance(o, (JSClass, JSFunction)):
        return (o.statics if isinstance(o, JSClass) else o.props).get(k, UNDEF)
    refuse("teavmJso.getProperty on %s .%s" % (type(o).__name__, k))


def js_set(o, k, v):
    if isinstance(o, dict):
        o[k] = v
    elif isinstance(o, JSObject):
        o.props[k] = v
    elif isinstance(o, JSClass):
        o.statics[k] = v
    elif isinstance(o, JSFunction):
        o.props[k] = v
    elif isinstance(o, list):
        o[int(k)] = v
    else:
        refuse("teavmJso.setProperty on %s .%s" % (type(o).__name__, k))


class Sister:
    def __init__(self, wasm_path, region_mb=128, snap="/tmp/sister-snap", body_text="", file_root=None):
        self.path = wasm_path
        self.file_root = file_root
        self.snap = snap
        self.body_text = body_text
        self.stdout_buf, self.stderr_buf = bytearray(), bytearray()
        self.sch = schedmod.Scheduler()   # teavmAsync: the image's event queue, run in time order (sched.py)
        self.net = schedmod.Net()          # vs.net: the image's sockets
        self.lines = []
        self.sb = []
        self.boxes = {}
        self.region_mb = region_mb

    # ── engine ──
    def engine(self):
        c = w.Config()
        c.wasm_gc = True
        c.wasm_function_references = True
        c.wasm_exceptions = True
        c.wasm_reference_types = True
        c.wasm_tail_call = True
        c.wasm_multi_memory = True
        c.max_wasm_stack = 2 * 2 ** 20   # the C API caps it at its async stack (2 MiB); 64 MiB panicked in engine creation
        if os.environ.get("SISTER_SERIAL_COMPILE"):
            c.parallel_compilation = False
        return w.Engine(c)

    def load(self):
        t = time.time()
        b = open(self.path, "rb").read()
        self.base = gcwasm.read_module(b)
        say("read", len(b), "bytes;", len(self.base["types"]), "types;", self.base["imported_funcs"], "imported funcs")
        self.eng = self.engine()
        self.store = w.Store(self.eng)
        # the image compiled once, serialized beside it (<image>.py.cwasm, this engine's config): wasmtime's compile of
        # a TeaVM image is minutes and gigabytes — a run deserializes it in seconds
        cw = self.path + ".py.cwasm"
        if os.path.exists(cw) and os.path.getmtime(cw) >= os.path.getmtime(self.path):
            self.module = w.Module.deserialize_file(self.eng, cw)
            say("deserialized %s in %.1fs" % (cw, time.time() - t))
        else:
            self.module = w.Module(self.eng, b)
            say("compiled in %.1fs" % (time.time() - t))
            open(cw + ".tmp", "wb").write(self.module.serialize())
            os.rename(cw + ".tmp", cw)
            say("serialized to " + cw)
        self.req = self._mem_requirements(b)

    def _mem_requirements(self, b):
        import json
        i = b.find(b"teavm.memoryRequirements")
        if i < 0:
            return {}
        j = b.index(b"}", i)
        return json.loads(b[i + len(b"teavm.memoryRequirements"):j + 1].decode())

    # ── imports ──
    def host_table(self):
        """{module: {name: python fn}} for every import a C-API host function can serve (types read from the image)"""
        st = self
        cons = {}

        def putc(buf, is_err):
            def f(c):
                if c == 10:
                    st.lines.append(buf.decode("utf-8", "replace"))
                    (sys.stderr if is_err else sys.stdout).write(buf.decode("utf-8", "replace") + "\n")
                    (sys.stderr if is_err else sys.stdout).flush()
                    del buf[:]
                else:
                    buf.append(c & 0xFF)
            return f

        cons["teavmConsole"] = {"putcharStdout": putc(self.stdout_buf, False), "putcharStderr": putc(self.stderr_buf, True)}
        cons["teavmMath"] = {k: getattr(math, k) for k in ("exp", "log", "ceil", "sqrt", "acos", "asin", "atan", "atan2",
                                                           "cos", "floor", "sin", "tan", "pow")}
        cons["teavmMath"]["random"] = lambda: __import__("random").random()
        cons["teavmMath"]["ceil"] = lambda x: float(math.ceil(x)) if math.isfinite(x) else x
        cons["teavmMath"]["floor"] = lambda x: float(math.floor(x)) if math.isfinite(x) else x

        def pw(x, y):
            try:
                return math.pow(x, y)
            except (OverflowError, ValueError):
                return float("inf") if x > 1 else float("nan")
        cons["teavmMath"]["pow"] = pw

        def dt(ms):
            import datetime
            return datetime.datetime.fromtimestamp(ms / 1000.0)
        cons["teavmDate"] = {
            "currentTimeMillis": lambda: float(int(time.time() * 1000)),
            "dateToString": lambda ms: dt(ms).strftime("%a %b %d %Y %H:%M:%S"),
            "getYear": lambda ms: dt(ms).year,
            "setYear": lambda ms, y: float(int(dt(ms).replace(year=y).timestamp() * 1000)),
            "getMonth": lambda ms: dt(ms).month - 1,
            "getDate": lambda ms: dt(ms).day,
            "create": lambda y, mo, d, h, mi, s: float(int(__import__("datetime").datetime(y, mo + 1, d, h, mi, s).timestamp() * 1000)),
            "createFromUTC": lambda y, mo, d, h, mi, s: float(int(__import__("calendar").timegm((y, mo + 1, d, h, mi, s)) * 1000)),
        }
        cons["wasm:js-string"] = {
            "fromCharCode": lambda c: chr(c & 0xFFFF),
            "concat": lambda a, b: a + b,
            "charCodeAt": lambda s, i: ord(s[i]),
            "length": lambda s: len(s),
            "substring": lambda s, a, b: s[a:b],
        }
        cons["teavm"] = {
            "createWeakRef": lambda v, ref, q: [v],
            "deref": lambda r: r[0],
            # no stack addresses here (no deobfuscator): an empty trace, as the JS runtime gives when it finds none
            "takeStackTrace": lambda name: {"getStack": lambda: []},
        }
        cons["teavmAsync"] = {"kill": self.sch.kill}
        cons["vs.net"] = self.net.imports(self.sch)
        cons["teavmJso"] = self.jso()
        cons["eve.process"] = eveheap.process_imports()["eve.process"]
        if self.file_root:
            # the process binding: windows are the domain files under file_root (shared with vs-eve-host's VS seat);
            # the body's relative paths (journal, exclusive-create tokens) resolve there too
            os.chdir(self.file_root)
            self.region = eveheap.FileRegion(self.file_root)
        else:
            self.region = eveheap.Region(self.region_mb * 2 ** 20, reserve=lambda name: 0)   # run.mjs / worker.mjs: a body text given -> reserveFor () => 0
        cons.update(eveheap.region_imports(self.region, self.snap, self.body_text))
        return cons

    def jso(self):
        def wrap_fn(fn, vararg, this_arg=False):
            return JSFunction(self, fn, this_arg, bool(vararg))

        def create_class(name, parent, ctor):
            return JSClass(name, parent, ctor)

        def define_method(cls, name, fn, vararg):
            cls.proto[name] = JSFunction(self, fn, True, bool(vararg), name)

        def define_static(cls, name, fn, vararg):
            cls.statics[name] = JSFunction(self, fn, False, bool(vararg), name)

        def call_fn(f, *args):
            if isinstance(f, JSFunction):
                return f.call(None, args)
            if callable(f):
                return f(*args)
            refuse("teavmJso.callFunction on %r" % (f,))

        def call_method(inst, method, *args):
            if inst is None:
                refuse("teavmJso.callMethod on the global %s" % method)
            f = js_get(inst, method)
            if isinstance(f, JSFunction):
                return f.call(inst, args)
            if callable(f):
                return f(*args)
            refuse("teavmJso.callMethod %s on %s" % (method, type(inst).__name__))

        def construct(ctor, *args):
            refuse("teavmJso.construct %r" % (ctor,))

        def create_function(*xs):
            body = xs[-1]
            fn = JS_BODIES.get(body)
            if fn is None:
                refuse("teavmJso.createFunction%d @JSBody %r" % (len(xs) - 1, body))
            return fn

        def hash_code(o):
            if isinstance(o, bool):
                return 1 if o else 0
            if isinstance(o, (int, float)):
                return int(o) & 0xFFFFFFFF if int(o) < 2 ** 31 else int(o) - 2 ** 32
            return id(o) & 0x7FFFFFFF

        t = {
            "stringBuiltinsSupported": lambda: 0,
            "isUndefined": lambda o: 1 if o is UNDEF else 0,
            "emptyArray": lambda: [],
            "appendToArray": lambda a, e: a.append(e),
            "unwrapBoolean": lambda v: 1 if v else 0,
            "wrapBoolean": lambda v: bool(v),
            "getProperty": js_get,
            "setProperty": js_set,
            "setPropertyPure": js_set,
            "global": lambda n: GLOBALS.get(n, UNDEF),
            "createClass": create_class,
            "defineMethod": define_method,
            "defineStaticMethod": define_static,
            "defineFunction": wrap_fn,
            "asFunction": lambda inst, p: js_get(inst, p),
            "instanceOf": lambda v, cls: 1 if isinstance(v, JSObject) and v.cls is cls else 0,
            "instanceOfOrNull": lambda v, cls: 1 if v is None or (isinstance(v, JSObject) and v.cls is cls) else 0,
            "sameRef": lambda a, b: 1 if a is b else 0,
            "hashCode": hash_code,
            "isPrimitive": lambda v, ty: 1,
        }
        for k in ("Byte", "Short", "Char", "Int", "Long", "Float", "Double"):
            t["wrap" + k] = lambda v: v
            t["unwrap" + k] = lambda v: v
        for i in range(32):
            t["callFunction%d" % i] = call_fn
            t["callMethod%d" % i] = call_method
            t["construct%d" % i] = construct
            t["createFunction%d" % i] = create_function
            t["arrayOf%d" % i] = lambda *xs: list(xs)
        return t

    def relay_table(self):
        """{"module.name": python fn} for the imports the adapter relays (GC handles as i32)"""
        st = self

        def box(h):
            st.boxes[len(st.boxes) + 1] = h
            return len(st.boxes)

        r = {
            "py.sb_push": lambda c: st.sb.append(chr(c & 0xFFFF)),
            "py.sb_take": lambda: ("".join(st.sb), st.sb.clear())[0],
            "py.str_len": lambda s: len(s),
            "py.str_char": lambda s, i: ord(s[i]),
            "py.nomatch": lambda n: print("SISTER-REFUSE call%d: the function ref is of no JS-callable type of the image"
                                          % n, flush=True),
            # strong refs (the image's string weak refs never clear here: named, one-turn sister)
            "teavm.createStringWeakRef": lambda s, held: ("strref", s),
            "teavm.stringDeref": lambda r: r[1],
            "teavmAsync.offer": st.sch.offer,
            "teavmJso.javaObjectToJS": lambda h, cls: JSObject(cls, h),
            "teavmJso.unwrapJavaObject": lambda o: o.java if isinstance(o, JSObject) else 0,
            "teavmJso.wrapObject": lambda o: refuse("teavmJso.wrapObject (needs teavm.jso.createWrapper)"),
        }
        return r

    def link(self):
        t0 = time.time()
        cons = self.host_table()
        relays = self.relay_table()
        adapt = []
        mem_imports = {}
        late_disp = []
        for mod, nm, kind, desc in self.base["imports"]:
            if kind == 0 and mod == "late" and gcwasm.needs_adapter(self.base, desc):
                late_disp.append((nm, desc))
            elif kind == 0 and gcwasm.needs_adapter(self.base, desc):
                adapt.append((mod, nm, desc))
        # the late-module linker: one funcref table of late functions, the base's late.c<k> / t<sig> dispatchers
        # in a module of their own, its prim imports (put, link, objIdx, thrIdx, s0) host functions
        self.late = latehost.Late(self.store, self.base, w)
        self.late.make_table()
        self.late.py_slot = w.Func(self.store, w.FuncType([w.ValType.i32(), w.ValType.i32()], [w.ValType.i32()]),
                                   self.late.slot)
        cons["late"] = self.late.host_functions()
        late_ex = {}
        if late_disp:
            dmod = w.Module(self.eng, self.late.base_dispatchers(late_disp))
            late_ex = w.Instance(self.store, dmod, [self.late.py_slot, self.late.table]).exports(self.store)
        extra = []
        # teavmAsync.offer's fn: a typed function ref (ref null $F) taking the instance — run_fn1 calls it at the pump
        for mod, nm, kind, desc in self.base["imports"]:
            if (mod, nm) == ("teavmAsync", "offer"):
                extra.append(("run_offer", self.base["types"][desc]["c"]["ps"][1][2]))
        self.js_types = gcwasm.js_callable_types(self.base)
        abytes, host, exports = gcwasm.build_adapter(self.base, adapt, extra, self.js_types)
        if os.environ.get("SISTER_DUMP_ADAPTER"):
            open(os.environ["SISTER_DUMP_ADAPTER"], "wb").write(abytes)
        amod = w.Module(self.eng, abytes)
        # a relayed import with no handle-specific body is the plain host function (non-null extern results, e.g.
        # wasm:js-string.fromCharCode: the adapter's ref.as_non_null is the only difference)
        for mod_, nm_, _ in adapt:
            if mod_ + "." + nm_ not in relays and nm_ in cons.get(mod_, {}):
                relays[mod_ + "." + nm_] = cons[mod_][nm_]
        ah = []
        for (nm, ps, rs) in host:
            ft = w.FuncType([_vt(p) for p in ps], [_vt(x) for x in rs])
            fn = relays.get(nm)
            if fn is None:
                fn = _refuser(nm)
            ah.append(w.Func(self.store, ft, _guard(nm, fn)))
        self.adapter = w.Instance(self.store, amod, ah)
        aex = self.adapter.exports(self.store)
        args = []
        for imp in self.module.imports:
            mod, nm, ty = imp.module, imp.name, imp.type
            if (mod, nm) in exports:
                args.append(aex[exports[(mod, nm)]])
            elif mod == "late" and nm in late_ex:
                args.append(late_ex[nm])
            elif isinstance(ty, w.FuncType):
                fn = cons.get(mod, {}).get(nm)
                if fn is None:
                    fn = _refuser(mod + "." + nm)
                args.append(w.Func(self.store, ty, _guard(mod + "." + nm, fn)))
            elif isinstance(ty, w.MemoryType):
                mn = max(self.req.get("min", 0), ty.limits.min, 1)
                mem = w.Memory(self.store, w.MemoryType(w.Limits(mn, ty.limits.max)))
                mem_imports[(mod, nm)] = mem
                args.append(mem)
            elif isinstance(ty, w.GlobalType):
                if (mod, nm) == ("teavmMemory", "heapOffset"):
                    v = (self.req.get("dataSize", 0) + 7) // 8 * 8
                elif (mod, nm) == ("teavmMemory", "maxSize"):
                    v = 2 ** 31 - 1
                else:
                    refuse("global import " + mod + "." + nm)
                args.append(w.Global(self.store, ty, w.Val.i32(v)))
            else:
                refuse("import kind %r %s.%s" % (ty, mod, nm))
        say("adapter: %d relayed imports, %d host functions, %d bytes; linked in %.1fs"
            % (len(adapt), len(host), len(abytes), time.time() - t0))
        t1 = time.time()
        self.import_args = args
        self.inst = w.Instance(self.store, self.module, args)
        say("instantiated in %.1fs" % (time.time() - t1))
        self.ex = self.inst.exports(self.store)
        self.late.base_exports = self.ex

    def main(self, argv):
        m = self.ex["main"]
        f = m.value(self.store) if isinstance(m, w.Global) else m
        if isinstance(f, JSFunction):
            return f.call(None, [list(argv)])
        return self.call_js(f, [list(argv)])

    def call_js(self, fn, xs):
        """call an image function ref with JS values through the adapter's call<n> (its own standalone type)"""
        ex = self.adapter.exports(self.store)
        name = "call%d" % len(xs)
        if name not in ex:
            refuse("no JS-callable function type of %d params in the image" % len(xs))
        r = ex[name](self.store, fn, *xs)
        return r

    def run_offer(self, inst, fn):
        self.adapter.exports(self.store)["run_offer"](self.store, inst, fn)

    def pump(self, until=None):
        """run the image's events in time order (sched.Scheduler) until none can run; -> events left parked"""
        return self.sch.run(self.run_offer, self.net, until)


# The JavaScript globals an image reads (teavmJso.global): each the host's own meaning, added as an image asks.
GLOBALS = {
    "performance": {"now": lambda: (time.perf_counter() - T0) * 1000.0},   # ms since this host started
}
# The @JSBody sources a TeaVM image passes to createFunction<n> (its string table, read from the image: every
# "return …;" body of the Eve-fill and route2 sister images, 2026-11-23). This host is not a JavaScript engine: each
# body is its meaning over this file's JS value model; any other body refuses by name.
JS_BODIES = {
    "return str;": lambda s: s,
    "return crypto!=null;": lambda: False,                   # no Web Crypto here: Java's own entropy path
    "return navigator.hardwareConcurrency;": lambda: 1,      # one thread: the one-thread binding
    "return object.toString();": lambda o: o if isinstance(o, str) else ("undefined" if o is UNDEF else str(o)),
    "return typeof obj=='undefined';": lambda o: o is UNDEF,
}


def _vt(b):
    return {gcwasm.I32: w.ValType.i32(), gcwasm.I64: w.ValType.i64(), gcwasm.F32: w.ValType.f32(),
            gcwasm.F64: w.ValType.f64(), gcwasm.EXTERNREF: w.ValType.externref(),
            gcwasm.FUNCREF: w.ValType.funcref()}[b]


def _refuser(name):
    def f(*xs):
        refuse("import %s (no host implementation) called with %d args" % (name, len(xs)))
    return f


def _guard(name, fn):
    def g(*xs):
        try:
            return fn(*xs)
        except Refusal:
            raise
        except Exception as e:  # noqa: BLE001
            print("SISTER-HOST-ERROR in %s: %s: %s" % (name, type(e).__name__, e), flush=True)
            raise
    return g


def main(argv):
    path = argv[0]
    opts = {"--region-mb": "128", "--snap": "/tmp/sister-snap", "--body": "", "--turns": "1", "--file-root": ""}
    rest = []
    i = 1
    while i < len(argv):
        if argv[i] == "--":
            rest = argv[i + 1:]
            break
        if argv[i] == "--held-offers":
            opts["--held-offers"] = "1"
            i += 1
            continue
        if argv[i] == "--precompile":
            opts["--precompile"] = "1"
            i += 1
            continue
        opts[argv[i]] = argv[i + 1]
        i += 2
    if opts.get("--precompile"):
        s = Sister(os.path.abspath(path))
        s.load()
        return 0
    s = Sister(os.path.abspath(path), int(opts["--region-mb"]), opts["--snap"], opts["--body"],
               os.path.abspath(opts["--file-root"]) if opts["--file-root"] else None)
    s.load()
    s.link()
    # the pump: one main() per turn (route2.body's one-thread roles: the first entry is the boot turn, every later
    # one a serve turn); a turn that prints SISTER-DONE ends the session. --pause-ms between turns (the process
    # binding: the peer is another process)
    pause = float(opts.get("--pause-ms", "0")) / 1000.0
    for t in range(int(opts["--turns"])):
        if t and pause:
            time.sleep(pause)
        if any(l.endswith("SISTER-DONE") for l in s.lines):
            say("SISTER-DONE after %d turns" % t)
            break
        t1 = time.time()
        try:
            s.main(rest)
        except Refusal as e:
            say("TURN %d REFUSED %s" % (t, e))
            return 3
        except w.WasmtimeError as e:
            say("TURN %d TRAP %s" % (t, str(e)[:3000]))
            return 134
        if opts.get("--held-offers"):
            # the one-pump harness's discipline (jobs/p3-sister VERDICT (b)): the body's events are held, never run
            say("turn %d done in %.2fs (%d events held: --held-offers)" % (t, time.time() - t1, s.sch.pending()))
            continue
        try:
            left = s.pump()
        except Refusal as e:
            say("TURN %d REFUSED %s" % (t, e))
            return 3
        except w.WasmtimeError as e:
            say("TURN %d TRAP %s" % (t, str(e)[:3000]))
            return 134
        say("turn %d done in %.2fs (%d events run, %d parked)" % (t, time.time() - t1, s.sch.ran, left))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
