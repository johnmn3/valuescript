#!/usr/bin/env python3
"""EM4 held half (2026-10-20 ET) — ROWS-DIRECT (tooling, not product code): this half's program_runtime.vs rows EXECUTED with
no builder. Per the direction (validate incrementally; the coordinator's one collective bake over the merged tree is
the fixed-point proof), nothing here waits on a chain: kernel.wasm + runtime.wasm + the program-runtime module assembled from
program-runtime.wat (the DSL mirror scripts/dsl-port-gate checks IDENTICAL to program_runtime.vs) on one shared memory, linked
as vs/test/test-ledger/rows_direct_crypto.py links them; every import nothing here serves is a stub that raises.

  intern    the intern table ($tab_intern: open addressing in linear memory, the insert lock bit 0 of $bcache+32788):
            a keyword is one block per text (rt-kw-of twice, rt-kw-find), 50,000 new keywords across the table's grows each
            interned again to its own block and found, the lock bit clear after; chars (ASCII through the 128-slot table,
            the rest through the intern table) one block per code point; and C6's bar — the bytes a NEW keyword keeps, from
            the kernel's own per-class census (the rows vs.memstat reads), the name strings made before the lap
  lconj     $inline_val_p: a kernel LIST node copies inline only identical?'s scalar domain — rt-lconj takes nil, a number,
            a string, a keyword, a char; refuses (0) a vector or a map, which rides by reference; rt-acclist over items
            holding a vector answers a LIST view whose first IS the vector (runtime_first), over scalars a kernel list
  ratl      a ratio literal past 18 digits reads through $rat_make (Numbers.divide over BIGINTs): reduced, the sign on the
            numerator, a whole answer a Long when it fits and a BigInt when it does not

usage: rows_direct_intern.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm>      exit 0 only when every check PASSes"""
import ctypes, subprocess, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

FAILS = 0
def check(name, cond, detail=""):
    global FAILS
    print(("PASS " if cond else "FAIL ") + name + ((" [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: FAILS += 1

kpath, rpath, ppath = sys.argv[1:4]
c = w.Config(); c.signals_based_traps = False; c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def put(o, b): ctypes.memmove(base() + o, b, len(b))
def ld(o): return ctypes.c_int32.from_address(base() + o).value

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.name in provided: args.append(provided[im.name]); continue
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, im.type, mk((im.module, im.name))))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
R = inst(rpath, K)
prov = dict(K); prov.update(R)
P = inst(ppath, prov)
def row(name, *a): return P["prog:vs.core/" + name](store, *a)

STAGE = K["claim_region"](store)
def mkstr(b):
    if isinstance(b, str): b = b.encode()
    put(STAGE, b if b else b"\0")
    r = K["string_create"](store, STAGE, len(b)); assert r > 0, r
    return r
def rd(s):
    n = K["string_length"](store, s)
    return bytes(K["string_byte_at"](store, s, i) & 255 for i in range(n)).decode()
def traps(fn):
    try: fn(); return False
    except Exception: return True
def truthy(x):
    """a row's boxed boolean: BOOL_TRUE's typekey"""
    return x > 65535 and ld(x) == -1414812757

# ---- the per-class census (vs.memstat's banks): live bytes = Σ live blocks × block size + class 15's allocated bytes
SIZES = [K["class_to_block_size"](store, cl) if cl != 15 else 0 for cl in range(16)]
def live_bytes():
    s = row("rt-kstat-classes")
    lv = [ld(s + 4 * cl) for cl in range(16)]
    row("rt-kstat-free", s)
    s = row("rt-kstat-c15")
    c15 = ld(s + 8)
    row("rt-kstat-free", s)
    return sum(lv[cl] * SIZES[cl] for cl in range(16)) + c15

# ---- C6 alone (--c6 n): n names ":k<i>" made first (the probe's `(keyword (str "k" i))`), then the lap over their
# interning. The census (vs.memstat's banks, the probe's instrument) sees every block up to class 15; a table past
# 960 KB is ceil(size / 1 MiB) whole regions from claim_region ($alloc_sized), which no census counts, so the tables
# the lap grew are added by their capacities (each a doubling: 16 + 8 x capacity bytes) — both readings printed
if "--c6" in sys.argv:
    n = int(sys.argv[sys.argv.index("--c6") + 1])
    def table():
        t = ld(ld(65532) + 32788) & -2 if ld(65532) else 0
        return ld(t) if t > 0 else 0
    strs = [mkstr(":k%d" % i) for i in range(n)]
    cap0, b0 = table(), live_bytes()
    for s in strs: row("rt-kw-of", s)
    b1, cap1 = live_bytes(), table()
    raw, cp = 0, (cap0 * 2 if cap0 else 64)
    while cap1 and cp <= cap1:
        sz = 16 + 8 * cp
        if sz > 983040: raw += -(-sz // 1048576) * 1048576
        cp *= 2
    print("C6 n=%d table %d->%d slots kept/keyword census %.1f total %.1f" % (n, cap0, cap1, (b1 - b0) / n, (b1 - b0 + raw) / n))
    sys.exit(0)

# ---- intern: keywords
a1 = row("rt-kw-of", mkstr(":a")); a2 = row("rt-kw-of", mkstr(":a"))
check("intern rt-kw-of ':a' twice: one block", a1 > 65535 and a1 == a2, (a1, a2))
check("intern rt-kw? of it", truthy(row("rt-kw?", a1)))
check("intern rt-kw-find ':a' answers that block", row("rt-kw-find", mkstr(":a")) == a1)
check("intern rt-kw-find of a text never made answers 0", row("rt-kw-find", mkstr(":no-such-keyword-7f3a")) == 0)
check("intern rt-kw-str reads its text back", rd(row("rt-kw-str", a1)) == ":a")
xy = row("rt-kw-of", mkstr(":x/y"))
check("intern a namespaced keyword is its own block, found again", xy not in (0, a1) and row("rt-kw-of", mkstr(":x/y")) == xy)

def lock_word():
    b = ld(65532)
    return ld(b + 32788)

N = 50000
names = [mkstr(":k%d" % i) for i in range(N)]
kws = [row("rt-kw-of", s) for s in names]
check("intern %d new keywords: %d distinct blocks" % (N, N), len(set(kws)) == N and min(kws) > 65535, len(set(kws)))
again = [row("rt-kw-of", mkstr(":k%d" % i)) for i in range(N)]
bad = sum(1 for x, y in zip(kws, again) if x != y)
check("intern each interned again (a fresh string of its text) answers its own block, across the grows", bad == 0, f"{bad} differ")
bad = sum(1 for i in range(0, N, 7) if row("rt-kw-find", mkstr(":k%d" % i)) != kws[i])
check("intern rt-kw-find finds every 7th of them", bad == 0, f"{bad} differ")
bad = sum(1 for i in range(0, N, 997) if rd(row("rt-kw-str", kws[i])) != ":k%d" % i)
check("intern each keyword's text reads back (a sample)", bad == 0, f"{bad} differ")
check("intern ':a' still the block it was after the grows", row("rt-kw-of", mkstr(":a")) == a1)
lw = lock_word()
t = lw & -2
check("intern the root word's lock bit is clear after every insert", lw & 1 == 0, hex(lw & 0xffffffff))
cap, cnt = ld(t), ld(t + 4)
check("intern the table: a power-of-two capacity, at most three quarters full, every entry counted",
      cap & (cap - 1) == 0 and 4 * cnt <= 3 * cap and cnt >= N + 2, f"cap {cap} count {cnt}")
entries = sum(1 for i in range(cap) if ld(t + 16 + 8 * i + 4) != 0)
check("intern the table's non-empty slots are its count", entries == cnt, f"{entries} slots, count {cnt}")

# ---- C6: the bytes a NEW keyword keeps — each n in a fresh process (this file run with --c6 <n>), from an empty table
C6 = []
for n in (1000, 10000, 50000):
    out = subprocess.run([sys.executable, __file__, kpath, rpath, ppath, "--c6", str(n)], capture_output=True, text=True)
    line = [l for l in out.stdout.splitlines() if l.startswith("C6 ")]
    if out.returncode != 0 or not line:
        check("intern C6 lap (%d names) ran" % n, False, (out.stdout + out.stderr)[-300:]); continue
    print(line[0], flush=True)
    wd = line[0].split(); census, total = float(wd[-3]), float(wd[-1])
    check("intern C6 a new keyword keeps <= 587 B (rows-direct, %d names, its tables included)" % n, total <= 587,
          "%.1f B/keyword (census %.1f)" % (total, census))

# ---- intern: chars
def box(i): return P["leg:runtime.box-i32"](store, i)
def unbox(x): return P["leg:runtime.unbox-i32"](store, x)
def ch(cp): return row("rt-char-of-code", box(cp))
for cp in (97, 0, 127, 955, 8364, 128512, 1114111):
    c1, c2 = ch(cp), ch(cp)
    check("intern char U+%04X: one block, a char, its code point" % cp,
          c1 > 65535 and c1 == c2 and truthy(row("rt-char?", c1)) and unbox(row("rt-ch-code", c1)) == cp, (c1, c2))
lam = row("rt-char-of-text", mkstr("λx"))
check("intern the char a string begins with is the code point's block (λ, through the intern table)", lam == ch(955))
check("intern a char's bytes are no keyword's: the λ char is not a keyword", not truthy(row("rt-kw?", lam)))

# ---- lconj: identical?'s scalar domain inline, every other value by reference
l0 = row("rt-list0")
for nm, v in (("nil", 0), ("a boxed int", box(5)), ("a string", mkstr("s")),
              ("a keyword", a1), ("a char", ch(97))):
    check("lconj takes %s inline" % nm, row("rt-lconj", l0, v) > 0)
vec = row("rt-vec0")
check("lconj refuses a vector (0): it rides by reference", row("rt-lconj", l0, vec) == 0)
acc = row("rt-accnew"); row("rt-accpush", acc, vec); row("rt-accpush", acc, a1)
lv = row("rt-acclist", acc)
f = row("rt-seqat", lv, row("rt-seqkind", lv), box(0))
check("lconj rt-acclist over [vector keyword] answers a seq view whose first IS the vector", truthy(row("rt-seqview?", lv)) and f == vec, (f, vec))
acc = row("rt-accnew"); row("rt-accpush", acc, a1); row("rt-accpush", acc, box(7))
kl = row("rt-acclist", acc)
check("lconj rt-acclist over scalars answers a kernel list", truthy(row("rt-klist?", kl)))

# ---- ratl: a ratio literal past 18 digits
def ratio(text):
    return P["ratl"](store, mkstr(text))
def num_text(x):
    """an exact number's text (rt-str1); a Long's printer is the corpus's (bake.pr-str, a stub here), so a small whole
    answer is read by identical? against the box of its value (identical? compares numbers by content)"""
    for i in range(-8, 9):
        if truthy(row("rt-ident?", x, box(i))): return str(i)
    return rd(row("rt-str1", x))
for lit, want, is_ratio in (("1/1000000000000000000", "1/1000000000000000000", True),
                            ("-1/340282366920938463463374607431768211456", "-1/340282366920938463463374607431768211456", True),
                            ("6/4000000000000000000", "3/2000000000000000000", True),
                            ("1/-3000000000000000000", "-1/3000000000000000000", True),
                            ("20000000000000000000/10000000000000000000", "2", False),
                            ("36893488147419103232/2", "18446744073709551616", False)):
    try:
        x = ratio(lit); txt = num_text(x)
        check("ratl %s reads as %s" % (lit, want), txt == want and truthy(row("rt-ratio?", x)) == is_ratio, txt)
    except Exception as e:
        check("ratl %s reads as %s" % (lit, want), False, str(e)[:160])
check("ratl a zero denominator past 18 digits traps", traps(lambda: ratio("1/0000000000000000000")))

print("ROWS-DIRECT-INTERN: %s (%d failing)" % ("PASS" if FAILS == 0 else "FAIL", FAILS), flush=True)
sys.exit(0 if FAILS == 0 else 1)
