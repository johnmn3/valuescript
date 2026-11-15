#!/usr/bin/env python3
"""kernel_codec.py (tooling, not product code) — the eve.net.codec/encode check (core down, Phase 2; KE-1): every case
of a case set (codec.cases, doubles.cases, … — an EDN value a line: maps with any keys, sets, vectors, lists, strings,
keywords, symbols, chars, integers, doubles, nil, booleans) built as a VS value in a test kernel and handed to eve's encode compiled INTO it (eve.net.codec + eve.net.bytes through
`valuescript.wasm compile pair` and toolchain/eve-kernel: vs/test-kernels/codec/vs/eve_kernel_test/eve_codec.vs,
collated by codec_collator.vs) — its export eve_net_codec__encode answering {:root key-hex :set-root? … :blocks {…}}
as eve-core's map; the line written is `<case> => <root> <block count>`, compared with eve's answer on its reference
host, the JVM (<set>.expected, written by jvm_codec.clj). A case the codec refuses throws: on the JVM its ex-info of
:type :unencodable, in the kernel eve-core's ex-info raised as the payload of the exception tag ec_exn — read here off
the uncaught exception (wasmtime's exnref) — so the line written is `UNENCODABLE <its message>`, compared with the JVM's
(`jvm_codec.clj messages`); codec.cases' expectations, written before the throw path, name no message (`UNENCODABLE`).

The values are built with eve-core's own constructors: ec_box_i32 / ec_mk_lng (an integer past int32) / ec_dbl (a
double) / ec_box_bool / ec_box_nil, ec_str_new / ec_kw_new (the bytes written at +24), ec_vc / ec_vj (a vector
literal), hm_create / ec_assoc3 (a map), ec_hash_set0 / ec_conj (a set), ec_list0 / ec_conj (a list, built from its
last element).

  python3 kernel_codec.py <test-kernel.wasm> <cases> <expected>   exit 0 iff every case answers what the JVM answers
"""
import ctypes, math, re, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

argv = sys.argv[1:]
run_export = None
if "--run" in argv:   # `--run <export>`: case i's value is <export>(i) — the lazy set's thunks, compiled into the kernel
    j = argv.index("--run"); run_export = argv[j + 1]; del argv[j:j + 2]
kpath, cases_path, expected_path = argv[:3]
fixtures_path = argv[3] if len(argv) > 3 else None
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); mod = w.Module.from_file(eng, kpath)
store = mem = x = None
def fresh():
    """a new kernel instance on a new memory: each case starts on a clean kernel (eve-core frees little)"""
    global store, mem, x
    store = w.Store(eng)
    mem = w.SharedMemory(eng, w.MemoryType(w.Limits(64, 32768), shared=True))
    x = w.Instance(store, mod, [mem]).exports(store)
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def i32(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def u8(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_uint8))[0]
def put8(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_uint8))[0] = v
def call(name, *a): return x[name](store, *a)

# ── the EDN subset the cases are written in ──────────────────────────────────────────────────────────────────────
TOK = re.compile(r'[\s,]*(?:(\[|\]|\{|\}|#\{|\(|\))|"((?:[^"\\]|\\.)*)"|([^\s,\[\]{}()"]+))')
def parse(s):
    toks = []
    pos = 0
    while True:
        m = TOK.match(s, pos)
        if not m or m.end() == pos: break
        pos = m.end()
        if m.group(1): toks.append(("p", m.group(1)))
        elif m.group(2) is not None: toks.append(("s", bytes(m.group(2), "utf-8").decode("unicode_escape").encode("latin-1").decode("utf-8")
                                                   if "\\" in m.group(2) else m.group(2)))
        else: toks.append(("a", m.group(3)))
    def read(i):
        k, t = toks[i]
        if k == "p" and t == "[":
            out = []; i += 1
            while toks[i] != ("p", "]"):
                v, i = read(i); out.append(v)
            return ("vec", out), i + 1
        if k == "p" and t == "{":
            out = []; i += 1
            while toks[i] != ("p", "}"):
                a, i = read(i); b, i = read(i); out.append((a, b))
            return ("map", out), i + 1
        if k == "p" and t in ("#{", "("):
            out = []; i += 1
            while toks[i] != ("p", "}" if t == "#{" else ")"):
                v, i = read(i); out.append(v)
            return ("set" if t == "#{" else "list", out), i + 1
        if k == "s": return ("str", t), i + 1
        if t == "nil": return ("nil", None), i + 1
        if t in ("true", "false"): return ("bool", t == "true"), i + 1
        if t.startswith(":"): return ("kw", t), i + 1
        if t.startswith("\\") and len(t) == 2: return ("char", ord(t[1])), i + 1
        names = {"\\newline": 10, "\\space": 32, "\\tab": 9, "\\backspace": 8, "\\formfeed": 12, "\\return": 13}
        if t in names: return ("char", names[t]), i + 1
        if re.match(r"^-?[0-9]+$", t): return ("int", int(t)), i + 1
        if t in ("##Inf", "##-Inf", "##NaN"): return ("dbl", {"##Inf": math.inf, "##-Inf": -math.inf, "##NaN": math.nan}[t]), i + 1
        if re.match(r"^-?[0-9]+(\.[0-9]*)?([eE][-+]?[0-9]+)?$", t): return ("dbl", float(t)), i + 1
        if re.match(r"^[A-Za-z*+!_?<>=-][A-Za-z0-9*+!_?<>=./-]*$", t): return ("sym", t), i + 1
        raise ValueError(f"not in the cases' EDN subset: {t}")
    v, _ = read(0)
    return v

def text(ctor, s):
    bs = s.encode("utf-8")
    b = call(ctor, len(bs))
    for i, c in enumerate(bs): put8(b + 24 + i, c)
    return b

def build(v):
    k, d = v
    if k == "nil": return call("ec_box_nil", 0)
    if k == "bool": return call("ec_box_bool", 1 if d else 0)
    if k == "int": return call("ec_box_i32", d) if -2**31 <= d < 2**31 else call("ec_mk_lng", d)
    if k == "dbl": return call("ec_dbl", d)
    if k == "str": return text("ec_str_new", d)
    if k == "kw": return text("ec_kw_new", d)
    if k == "sym": return call("string_to_symbol", text("ec_str_new", d))
    if k == "char": return call("ec_char_new", d)
    if k == "vec":
        es = [build(e) for e in d]
        r = call("ec_vc")
        for e in es: r = call("ec_vj", r, e)
        return r
    if k == "set":
        r = call("ec_hash_set0")
        for e in d: r = call("ec_conj", r, build(e))
        return r
    if k == "list":
        r = call("ec_list0")
        for e in reversed(d): r = call("ec_conj", r, build(e))
        return r
    m = call("hm_create")
    for a, b in d: m = call("ec_assoc3", m, build(a), build(b))
    return m

def read_text(s):
    return bytes(u8(s + 24 + i) for i in range(i32(s + 16))).decode("utf-8")

EC_EXI = 1852405861   # eve-core's ex-info type word ("exin")
def thrown():
    """the payload of the exception the last call raised (eve-core's ec_exn tag carries one i32), or None"""
    ctx = store._context()
    if not _ffi.wasmtime_context_has_exception(ctx): return None
    exn = _ffi.wasmtime_exnref_t()
    if not _ffi.wasmtime_context_take_exception(ctx, ctypes.byref(exn)): return None
    val = _ffi.wasmtime_val_t()
    err = _ffi.wasmtime_exnref_field(ctx, ctypes.byref(exn), 0, ctypes.byref(val))
    if err: return None
    return val.of.i32

EC_HEX = 2019911781   # eve-core's host-exception type word ("ehex"): a JDK class's raise, +4 the class, +8 the message
def esc(m): return m.replace("\n", "\\n")   # as jvm_codec.clj's esc: a message's newlines on one line
def message(p): return esc(read_text(p)) if p >= 65536 and call("ec_stringp", p) else ""   # nil's: ""

def refusal(p):
    """`UNENCODABLE <message>` of a thrown ex-info of :type :unencodable, else `THROWN <class>: <message>` — what was
    thrown as jvm_codec.clj prints it"""
    if p is None or p < 65536: return f"THROWN {p}"
    if i32(p) == EC_HEX: return f"THROWN {read_text(i32(p + 4))}: {message(i32(p + 8))}"
    if i32(p) != EC_EXI: return f"THROWN {p}"
    msg = message(i32(p + 4))
    ty = call("ec_get2", i32(p + 8), text("ec_kw_new", ":type"))
    if ty >= 65536 and read_text(ty) == ":unencodable": return "UNENCODABLE " + msg
    return "THROWN clojure.lang.ExceptionInfo: " + msg

def encode(line, i):
    fresh()
    try:
        v = call(run_export, call("ec_box_i32", i)) if run_export else build(parse(line))
        r = call("eve_net_codec__encode", v)
    except Exception as e:
        p = thrown()
        if p is None: raise
        return refusal(p)
    root = call("ec_get2", r, text("ec_kw_new", ":root"))
    blocks = call("ec_get2", r, text("ec_kw_new", ":blocks"))
    n = call("ec_count", blocks)
    return f"{read_text(root)} {i32(n + 16) if n >= 65536 else n}"

# the kernel's own block images (vs/test/vs/fixtures/vsv2-blocks.edn: each value's blocks cut out of a VS program's slab
# by vs.net.walk, scripts/gen-net-fixtures): a case whose text is a row's :value is also checked against the row's :root —
# the kernel's own map / vector blocks — so equal roots say eve's blocks ARE the kernel's, byte for byte (each block's
# key is the SHA-256 of its image, every child's key inside its parent's)
kernel_roots = {}
if fixtures_path:
    fx = open(fixtures_path, encoding="utf-8").read()
    for m in re.finditer(r'\{:name "[^"]+" :value "((?:[^"\\]|\\.)*)" :root "([0-9a-f]+)"', fx):
        kernel_roots[re.sub(r'\\(.)', r'\1', m.group(1))] = m.group(2)
expected = {}
for l in open(expected_path, encoding="utf-8"):
    if " => " in l:
        k, v = l.rstrip("\n").rsplit(" => ", 1); expected[k] = v
good = bad = kgood = kbad = 0
lines = [l.rstrip("\n") for l in open(cases_path, encoding="utf-8") if l.strip()]
for ci, line in enumerate(lines):
    want = expected.get(line)
    try:
        got = encode(line, ci)
    except Exception as e:
        # the trap's first frames name where (a kernel built with wat2wasm --debug-names carries the function names)
        fr = [l.strip() for l in str(e).splitlines() if re.match(r"^\s*[0-9]+:", l)][:3]
        got = "TRAP " + (" · ".join(fr) if fr else str(e).splitlines()[0])[:240]
    ok = got == want or (want == "UNENCODABLE" and got.startswith("UNENCODABLE "))
    if ok: good += 1
    else:
        bad += 1
        print(f"DIFF {line[:100]}\n  got: {got}\n  jvm: {want}")
    if line in kernel_roots and not (want or "").startswith("UNENCODABLE"):
        if got.split(" ")[0] == kernel_roots[line]: kgood += 1
        else:
            kbad += 1
            print(f"DIFF (the kernel's own blocks) {line[:100]}\n  got: {got}\n  kernel: {kernel_roots[line]}")
label = "" if cases_path.endswith("/codec.cases") else f" ({cases_path.rsplit('/', 1)[-1]})"
print(f"EVE-KERNEL codec encode{label}: {good}/{good + bad} cases answer as the JVM")
if kgood + kbad:
    print(f"EVE-KERNEL codec encode{label}: {kgood}/{kgood + kbad} fixture values' blocks are the kernel's own (vsv2-blocks.edn roots)")
sys.exit(0 if bad == 0 and good > 0 and kbad == 0 else 1)
