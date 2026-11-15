#!/usr/bin/env python3
"""kernel_values.py (tooling, not product code) — KE-2's grading driver (lanes/KE2-value-layer.md C2, C4, C6, C7, C9):
`=` and `hash` of every case of a case set (ke2/values.cases: scalars; ke2/colls.cases: collections), three ways —

  kernel    eve's side of the kernel: each value built in kernel.wasm by eve-core's own constructors (as kernel_codec.py
            builds them), `=` by the kernel's eve-side entry point (ec_equals today; KE2_EQ names another) and `hash` by
            the value layer's (KE2_HASH, default ec_hash — no such export exists before KE-2's C1 / C2: the column reads
            "no entry point" and the case does not pass). A kind eve-core has no constructor for (a bigint, a ratio, a
            decimal: KE-1 §5, by design) reads "no kind".
  language  the language's own `=` and `hash` (role 1, ARCHITECTURE.md §3; program_runtime.vs eqv_m / hash_raw): the cases
            compiled as ONE program in a user namespace on the shipped CLI (vs/bin/vs) — for collections, the kernel's own
            collections (C9's native arm); then the scalar cases' `=` in a `{:vs/lang true}` namespace, VS's second model.
  jvm       Clojure on the JVM (<set>.expected, written by jvm_values.clj): `(= a b)`, `(hash a)`, `(hash b)`, and the
            language model's `=` where VS's documents define it — two numbers that are each a Long within ±2^53 or a
            Double compare by value (`==`: semantics.md "a number with a number"; program_runtime.vs eq_raw's numk arm),
            anything else as `=` — `-` (recorded, not graded) for an exact number or a long past 2^53.

A case is a line of two values, `<a> <b>`, in the EDN subset kernel_codec.py reads plus `1N` `1/2` `1.5M` and the
generators `#gen/vec N` `#gen/list N` (0 … N-1), `#map/<k> N` `#set/<k> N` (key i is :k<i> for kw, "k<i>" for str, i for
num, [i] for coll; a map's value is i), each with a `-rev` form built in reverse insertion order. A line
`intern <keyword or symbol>` is a C4 row: the name made twice at run time — the kernel's answer is whether the two are one
value (identity); the JVM's `identical?` is printed beside it (a keyword is interned there, a symbol is not).

  python3 kernel_values.py <kernel.wasm> <cases> <expected> [--vs <launcher>] [--no-lang]
Exits 0 only when every case answers as the JVM in every graded column, the kernel's `hash` included.
"""
import ctypes, math, os, re, subprocess, sys, tempfile
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

argv = sys.argv[1:]
VS = None; LANG = True
if "--vs" in argv:
    j = argv.index("--vs"); VS = argv[j + 1]; del argv[j:j + 2]
if "--no-lang" in argv:
    argv.remove("--no-lang"); LANG = False
kpath, cases_path, expected_path = argv[:3]
EQ = os.environ.get("KE2_EQ", "ec_equals")
HASH = os.environ.get("KE2_HASH", "ec_hash")
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); mod = w.Module.from_file(eng, kpath)
EXPORTS = {e.name for e in mod.exports}
store = mem = x = None
def fresh():
    global store, mem, x
    store = w.Store(eng)
    mem = w.SharedMemory(eng, w.MemoryType(w.Limits(64, 32768), shared=True))
    x = w.Instance(store, mod, [mem]).exports(store)
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def i32(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def i64(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int64))[0]
def put8(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_uint8))[0] = v
def call(name, *a): return x[name](store, *a)

# ── the cases' EDN subset ───────────────────────────────────────────────────────────────────────────────────────
TOK = re.compile(r'[\s,]*(?:(\[|\]|\{|\}|#\{|\(|\))|"((?:[^"\\]|\\.)*)"|([^\s,\[\]{}()"]+))')
class NoKind(Exception): pass
def tokens(s):
    out, pos = [], 0
    while True:
        m = TOK.match(s, pos)
        if not m or m.end() == pos: break
        pos = m.end()
        if m.group(1): out.append(("p", m.group(1)))
        elif m.group(2) is not None:
            t = m.group(2)
            out.append(("s", bytes(t, "utf-8").decode("unicode_escape").encode("latin-1").decode("utf-8") if "\\" in t else t))
        else: out.append(("a", m.group(3)))
    return out
NAMES = {"\\newline": 10, "\\space": 32, "\\tab": 9, "\\backspace": 8, "\\formfeed": 12, "\\return": 13}
def read(toks, i):
    k, t = toks[i]
    if k == "p" and t in ("[", "{", "#{", "("):
        close = {"[": "]", "{": "}", "#{": "}", "(": ")"}[t]; out = []; i += 1
        while toks[i] != ("p", close):
            v, i = read(toks, i); out.append(v)
        if t == "{": return ("map", list(zip(out[::2], out[1::2]))), i + 1
        return ({"[": "vec", "#{": "set", "(": "list"}[t], out), i + 1
    if k == "s": return ("str", t), i + 1
    if t.startswith("#") and "/" in t:   # a generator: its count follows
        n, i = read(toks, i + 1)
        return ("gen", (t[1:], n[1])), i
    if t == "nil": return ("nil", None), i + 1
    if t in ("true", "false"): return ("bool", t == "true"), i + 1
    if t.startswith(":"): return ("kw", t), i + 1
    if t in NAMES: return ("char", NAMES[t]), i + 1
    if t.startswith("\\") and len(t) == 2: return ("char", ord(t[1])), i + 1
    if re.match(r"^-?[0-9]+$", t): return ("int", int(t)), i + 1
    if re.match(r"^-?[0-9]+N$", t): return ("bigint", int(t[:-1])), i + 1
    if re.match(r"^-?[0-9]+/[0-9]+$", t): return ("ratio", t), i + 1
    if re.match(r"^-?[0-9]+(\.[0-9]*)?([eE][-+]?[0-9]+)?M$", t): return ("decimal", t), i + 1
    if t in ("##Inf", "##-Inf", "##NaN"): return ("dbl", {"##Inf": math.inf, "##-Inf": -math.inf, "##NaN": math.nan}[t]), i + 1
    if re.match(r"^-?[0-9]+(\.[0-9]*)?([eE][-+]?[0-9]+)?$", t): return ("dbl", float(t)), i + 1
    if re.match(r"^[A-Za-z*+!_?<>=-][A-Za-z0-9*+!_?<>=./-]*$", t): return ("sym", t), i + 1
    raise ValueError(f"not in the cases' EDN subset: {t}")
def parse_pair(line):
    toks = tokens(line)
    a, i = read(toks, 0); b, i = read(toks, i)
    assert i == len(toks), f"a case is two values: {line}"
    return a, b

def gen_items(tag, n):
    """a generator's entries, in insertion order: [(key, value)] for a map, [elem] for a set / vector / list"""
    kind, _, sub = tag.partition("/")
    rev = sub.endswith("-rev"); sub = sub[:-4] if rev else sub
    order = list(range(n))[::-1] if rev else list(range(n))
    if kind == "gen": return kind, sub, [("int", i) for i in range(n)]
    key = {"kw": lambda i: ("kw", f":k{i}"), "str": lambda i: ("str", f"k{i}"), "num": lambda i: ("int", i),
           "coll": lambda i: ("vec", [("int", i)])}[sub]
    if kind == "map": return kind, sub, [(key(i), ("int", i)) for i in order]
    return kind, sub, [key(i) for i in order]

# ── the kernel arm: eve-core's constructors ───────────────────────────────────────────────────────────────────
def text(ctor, s):
    bs = s.encode("utf-8"); b = call(ctor, len(bs))
    for i, ch in enumerate(bs): put8(b + 24 + i, ch)
    return b
def build(v):
    k, d = v
    if k == "nil": return call("ec_box_nil", 0)
    if k == "bool": return call("ec_box_bool", 1 if d else 0)
    if k == "int": return call("ec_box_i32", d) if -2**31 <= d < 2**31 else call("ec_mk_lng", d)
    if k == "dbl": return call("ec_dbl", d)
    if k in ("bigint", "ratio", "decimal"): raise NoKind(k)
    if k == "str": return text("ec_str_new", d)
    if k == "kw": return text("ec_kw_new", d)
    if k == "sym": return call("string_to_symbol", text("ec_str_new", d))
    if k == "char": return call("ec_char_new", d)
    if k == "gen":
        kind, sub, items = gen_items(*d)
        if kind == "gen": return build(("vec" if sub == "vec" else "list", items))
        return build((kind, items))
    if k == "vec":
        es = [build(e) for e in d]; r = call("ec_vc")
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
def boolean(v):
    t = i32(v)
    return "true" if t == -1414812757 else "false" if t == -2004318072 else f"<not a boolean: {v}>"
def integer(v):
    """a VS integer value back (a raw scalar, an INT32 box, a `lng`-marked long)"""
    if 0 < v < 65536: return str(v)
    tk = i32(v)
    if tk == -791621423: return str(i32(v + 16))
    if tk == -151587082 and i64(v + 8) == 0x20676e6c32415055: return str(i64(v + 24))
    return f"<value {v}>"

def kernel_case(line):
    fresh()
    if line.startswith("intern "):
        v = tokens(line[7:])[0][1]
        try:
            a = build(read(tokens(v), 0)[0]); b = build(read(tokens(v), 0)[0])
        except Exception as e: return {"intern": "TRAP " + str(e).splitlines()[0][:100]}
        return {"intern": "true" if a == b else "false"}
    try:
        A, B = parse_pair(line)
        a = build(A); b = build(B)
    except NoKind as e: return {"eq": f"no kind ({e})", "ha": f"no kind ({e})", "hb": f"no kind ({e})"}
    out = {}
    try: out["eq"] = boolean(call(EQ, a, b))
    except Exception as e: out["eq"] = "TRAP " + str(e).splitlines()[0][:100]; fresh(); a = build(A); b = build(B)
    if HASH not in EXPORTS: out["ha"] = out["hb"] = "no entry point"
    else:
        try: out["ha"] = integer(call(HASH, a)); out["hb"] = integer(call(HASH, b))
        except Exception as e: out["ha"] = out["hb"] = "TRAP " + str(e).splitlines()[0][:100]
    return out

# ── the language arm: one program a model ─────────────────────────────────────────────────────────────────────
def vs_expr(v):
    """a generator as a VS expression building it (None for anything else: lit writes a literal back)"""
    k, d = v
    if k == "gen":
        kind, sub, _ = gen_items(*d); tag, n = d
        rev = "-rev" in tag
        rng = f"(reverse (range {n}))" if rev else f"(range {n})"
        key = {"kw": '(keyword (str "k" i))', "str": '(str "k" i)', "num": "i", "coll": "[i]"}.get(sub)
        if kind == "gen": return f"(vec (range {n}))" if sub == "vec" else f"(apply list (range {n}))"
        if kind == "map": return f"(reduce (fn [m i] (assoc m {key} i)) {{}} {rng})"
        return f"(reduce (fn [s i] (conj s {key})) #{{}} {rng})"
    return None
def vs_src_pair(line):
    """a case's two values as VS source: a generator's expression, else the literal written back from its parse"""
    toks = tokens(line); A, i = read(toks, 0); B, _ = read(toks, i)
    return vs_expr(A) or lit(A), vs_expr(B) or lit(B)
def lit(v):
    k, d = v
    if k == "nil": return "nil"
    if k == "bool": return "true" if d else "false"
    if k == "int": return str(d)
    if k == "bigint": return f"{d}N"
    if k in ("ratio", "decimal"): return d
    if k == "dbl":
        if math.isnan(d): return "##NaN"
        if math.isinf(d): return "##Inf" if d > 0 else "##-Inf"
        return repr(d)
    if k == "str": return '"' + d.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if k == "kw": return d
    if k == "sym": return f"(quote {d})"
    if k == "char":
        inv = {v: k for k, v in NAMES.items()}
        return inv.get(d, "\\" + chr(d))
    if k == "gen": return vs_expr(v)
    if k == "vec": return "[" + " ".join(lit(e) for e in d) + "]"
    if k == "list": return "(list " + " ".join(lit(e) for e in d) + ")"
    if k == "set": return "(hash-set " + " ".join(lit(e) for e in d) + ")"
    return "(hash-map " + " ".join(lit(a) + " " + lit(b) for a, b in d) + ")"

def intern_src(v):
    k, d = read(tokens(v), 0)[0]
    if k == "kw":
        ns, _, nm = d[1:].rpartition("/")
        return f'(identical? (keyword {chr(34) + ns + chr(34) if ns else "nil"} "{nm}") (keyword {chr(34) + ns + chr(34) if ns else "nil"} "{nm}"))'
    ns, _, nm = d.rpartition("/")
    return f'(identical? (symbol {chr(34) + ns + chr(34) if ns else "nil"} "{nm}") (symbol {chr(34) + ns + chr(34) if ns else "nil"} "{nm}"))'

WINDOW = int(os.environ.get("KE2_WINDOW", "16"))
def run_program(lines, model):
    """the cases as programs in a namespace of the model, WINDOW cases a program, one fresh process each (a program's
    temporaries are not reclaimed before it exits: MEASURED, all of colls.cases in one program passes 2 GiB of slab and
    traps), and a window that dies has each case it never printed rerun alone; answers {case index: [tokens]} and
    {case index: why} for a case that dies alone"""
    ns = "(ns ke2.grading-user)" if model == "user" else "(ns ke2.grading-lang {:vs/lang true})"
    def form(i):
        line = lines[i]
        if line.startswith("intern "): return f"(println {i} {intern_src(line[7:])})" if model == "user" else None
        a, b = vs_src_pair(line)
        return f"(println {i} (= {a} {b}) (hash {a}) (hash {b}))" if model == "user" else f"(println {i} (= {a} {b}))"
    def run(idx):
        body = [ns] + [form(i) for i in idx]
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, f"ke2_grading_{model}.vs")
            open(p, "w", encoding="utf-8").write("\n".join(body) + "\n")
            r = subprocess.run([VS, p], capture_output=True, text=True, cwd=d, timeout=600)
        got = {}
        for l in r.stdout.splitlines():
            parts = l.split()
            if parts and parts[0].isdigit(): got[int(parts[0])] = parts[1:]
        why = None
        if r.returncode != 0:
            trap = next((l.split("wasm trap:", 1)[1].strip() for l in r.stderr.splitlines() if "wasm trap:" in l), None)
            trip = next((l.strip() for l in r.stderr.splitlines() if "RUN-TRIP" in l), None)
            why = trap or trip or f"exit {r.returncode}"
        return got, why
    out, died = {}, {}
    for w0 in range(0, len(lines), WINDOW):
        idx = [i for i in range(w0, min(w0 + WINDOW, len(lines))) if form(i)]
        if not idx: continue
        got, why = run(idx); out.update(got)
        if why:
            for i in idx:
                if i in out: continue
                g1, w1 = run([i]); out.update(g1)
                if i not in out: died[i] = w1 or why
    return out, died

# ── grading ───────────────────────────────────────────────────────────────────────────────────────────────────
expected = {}
for l in open(expected_path, encoding="utf-8"):
    if " => " in l:
        k, v = l.rstrip("\n").rsplit(" => ", 1); expected[k] = v.split(" ")
lines = [l.rstrip("\n") for l in open(cases_path, encoding="utf-8") if l.strip() and not l.startswith(";")]
lang_user, died_user = run_program(lines, "user") if LANG and VS else ({}, {})
lang_lang, died_lang = run_program(lines, "lang") if LANG and VS else ({}, {})
for i, why in sorted(died_user.items()): lang_user[i] = ["DIED", why]
for i, why in sorted(died_lang.items()): lang_lang[i] = ["DIED", why]

tally = {k: [0, 0] for k in ("kernel =", "kernel hash", "language =", "language hash", "language {:vs/lang true} =",
                             "intern: kernel one value")}
unanswered = {"kernel =": {}, "kernel hash": {}}
def grade(name, got, want):
    if want == "-": return None
    if name in unanswered and (got.startswith("no kind") or got == "no entry point"):
        unanswered[name][got] = unanswered[name].get(got, 0) + 1
        return None
    t = tally[name]
    if got == want: t[0] += 1
    else: t[1] += 1
    return got == want
setname = os.path.basename(cases_path).rsplit(".", 1)[0]
print(f"| case | jvm `=` · hash a · hash b · lang `=` | kernel `=` · hash a · hash b | language `=` · hash a · hash b | language {{:vs/lang true}} `=` |")
print("|---|---|---|---|---|")
for i, line in enumerate(lines):
    want = expected.get(line)
    if want is None:
        print(f"| `{line[:80]}` | NO EXPECTATION (re-run with --jvm) | | | |"); tally["kernel ="][1] += 1; continue
    k = kernel_case(line)
    lu = lang_user.get(i, ["(missing)"]); ll = lang_lang.get(i, ["(missing)"])
    if line.startswith("intern "):
        # the kernel's: two makes of the name are one block (C4's bar). The language's identical? compares keywords and
        # symbols by content (program_runtime.vs f600 / ident_raw), so its answer is printed, not graded.
        ok_k = grade("intern: kernel one value", k["intern"], "true")
        print(f"| `{line}`{'' if ok_k else ' **DIFF**'} | identical? {want[0]} | one value: {k['intern']} | identical? {(lu or ['?'])[0]} (by content) | |")
        continue
    weq, wha, whb, wlang = want
    ok = [grade("kernel =", k["eq"], weq), grade("kernel hash", k["ha"], wha), grade("kernel hash", k["hb"], whb)]
    if lang_user:
        lu = lu + ["?"] * (3 - len(lu))
        ok += [grade("language =", lu[0], weq), grade("language hash", lu[1], wha), grade("language hash", lu[2], whb)]
    if lang_lang:
        ok.append(grade("language {:vs/lang true} =", (ll or ["?"])[0], wlang))
    flag = "" if all(o is not False for o in ok) else " **DIFF**"
    print(f"| `{line[:80]}`{flag} | {weq} · {wha} · {whb} · {wlang} | {k['eq']} · {k['ha']} · {k['hb']} "
          f"| {' · '.join(lu[:3])} | {(ll or ['?'])[0] if lang_lang else ''} |")
print()
bad = 0
for name, (g, b) in tally.items():
    un = unanswered.get(name, {})
    if g + b + sum(un.values()) == 0: continue
    tail = ("; unanswered: " + ", ".join(f"{n} {why}" for why, n in sorted(un.items()))) if un else ""
    bar = "the bar (one value)" if "intern" in name else "the JVM"
    print(f"EVE-KERNEL {setname} ({name}): {g}/{g + b + sum(un.values())} answer as {bar} · {b} differ{tail}")
    bad += b + sum(un.values())
sys.exit(0 if bad == 0 else 1)
