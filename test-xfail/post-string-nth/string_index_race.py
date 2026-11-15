#!/usr/bin/env python3
"""post-string-nth two-thread race test (tooling, not product code): THE INDEX WORD's CAS publication, executed.

program_runtime.vs publishes a big STRING_LEAF's classification (the word @+20) by CAS ($six_class) and then builds its
code-point index table under a second CAS (0 -> class -> 3 -> table, $six_table). This drives TWO OS threads, each its own
wasmtime Store with its own kernel + runtime + program-runtime instances over ONE shared memory (the mesh's shape, the
python `wasmtime` package as L03's probe and L04's kernel_direct.py `stress` use it), through ONE shared big leaf:
both release together from a barrier and read the leaf at many indices at once through the exported row
prog:vs.core/rt-str-char-at, the first reads past char 64 so both reach the classifier and the table builder together.

ORACLE (an independent one: Python's own str, whose index is the code point): every char the row answers equals
ord(s[k]); the char at the count answers not-found (0). AFTERWARDS, per leaf: the word is a table (tag 'cpix', naming the
leaf, c = len(s), the byte length, entry j = the byte offset of char 64j as Python encodes the prefix); the slab holds
EXACTLY ONE table naming the leaf (a byte scan of the whole memory for 'cpix' + the leaf's address — the loser of the
table CAS allocates nothing, so a second table would be a leak); and every nonzero word either thread ever saw is one of
the leaf's class word, 3 (building) or that table (the word was published once, never any other value). An ASCII leaf
races the classifier alone: word 1, no table.

usage: string_index_race.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm> [rounds]
exit 0 = every check passed. INFO lines (rounds in which a thread saw the word at 3, i.e. the table was being built by the
other thread while it read) say how often the race was actually hit; they are not a pass criterion."""
import ctypes, os, random, struct, sys, threading
import wasmtime as w
from wasmtime import _ffi as _ffi
def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

kpath, rpath, ppath = sys.argv[1:4]
ROUNDS = int(sys.argv[4]) if len(sys.argv) > 4 else 12
c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
mods = {p: w.Module.from_file(eng, p) for p in (kpath, rpath, ppath)}
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def ld(o): return ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0]
def st(o, v): ctypes.cast(base() + o, ctypes.POINTER(ctypes.c_int32))[0] = v
def put(o, b): ctypes.memmove(base() + o, b, len(b))

class Side:
    """one thread's world: its own Store and instances of the three modules over the shared memory"""
    def __init__(self, tid):
        self.store = w.Store(eng)
        self.K = self.inst(kpath, {}); self.K["alloc_set_current_thread_id"](self.store, tid)
        self.R = self.inst(rpath, self.K)
        prov = dict(self.K); prov.update(self.R)
        self.P = self.inst(ppath, prov)
        self.char_at = self.P["prog:vs.core/rt-str-char-at"]
        self.tcount = self.P["prog:vs.core/rt-text-count"]
    def inst(self, path, provided):
        m = mods[path]; args = []
        for im in m.imports:
            if im.module == "env" and im.name == "memory": args.append(mem); continue
            if im.name in provided: args.append(provided[im.name]); continue
            def mk(name):
                def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
                return f
            args.append(w.Func(self.store, im.type, mk((im.module, im.name))))
        i = w.Instance(self.store, m, args)
        return {e.name: i.exports(self.store)[e.name] for e in m.exports}
    def box(self, v):
        if 0 < v < 65536: return v
        b = self.K["alloc_block"](self.store, 3); self.K["eve_int32_cid"](self.store, b); st(b + 16, v); return b
    def unbox(self, x): return x if 0 < x < 65536 else ld(x + 16)

LEAF = struct.pack("<QQ", 0x9798999A9B9C9D32, 0xAAAAAAAAAAAAAAAA)
def big_leaf(side, data):
    """a STRING_LEAF over consecutive claimed regions, as program_runtime.vs $leaf_big lays it out (CID, length, word 0)"""
    n = len(data); regions = (n + 24 + (1 << 20) - 1) >> 20
    b = side.K["claim_region"](side.store); prev = b
    for _ in range(regions - 1):
        nx = side.K["claim_region"](side.store); assert nx == prev + (1 << 20), (nx, prev); prev = nx
    put(b, LEAF); st(b + 16, n); st(b + 20, 0); put(b + 24, data)
    return b

ok_all = True
def check(name, cond, detail=""):
    global ok_all
    print(("PASS " if cond else "FAIL ") + name + (("  [" + detail + "]") if detail else ""), flush=True)
    if not cond: ok_all = False

A, B = Side(1), Side(2)
ALPHA = ["a", "é", "€", "𝄞"]
rng = random.Random(20261013)
EDGE = [64, 65, 127, 128, 129, 4095, 4096, 4097]

def run_round(label, s, ascii_only):
    data = s.encode("utf-8"); n = len(s)
    leaf = big_leaf(A, data)
    # distinct index sets per thread (one shared leaf), edges and the last chars in both, the first read past char 64
    idx = [k for k in EDGE if k < n] + [n - 1, n - 2, n - 64, n // 2]
    pool = [rng.randrange(64, n) for _ in range(2400)]
    sets = [idx + pool[:1200] + [n], idx[::-1] + pool[1200:] + [n]]
    rng.shuffle(sets[0]); rng.shuffle(sets[1])
    bar = threading.Barrier(2); seen = [set(), set(), set()]; done = threading.Event(); bad = [[], []]; errs = []
    def reader(t, side):
        try:
            boxes = {k: side.box(k) for k in sets[t]}   # pre-boxed: the timed loop below allocates no index box
            bar.wait()
            for k in sets[t]:
                r = side.char_at(side.store, leaf, boxes[k], 0)
                got = ld(r + 20) if r else 0
                want = ord(s[k]) if k < n else 0
                if got != want and len(bad[t]) < 5: bad[t].append((k, got, want))
                seen[t].add(ld(leaf + 20) & 0xffffffff)
        except Exception as ex: errs.append(repr(ex))
    def observer():
        # a third thread that only polls the word (no wasm): it sees the 0 -> class -> 3 -> table transitions the readers' own
        # after-the-read samples miss, because a reader returns after the table is published
        while not done.is_set(): seen[2].add(ld(leaf + 20) & 0xffffffff)
    th = [threading.Thread(target=reader, args=(0, A)), threading.Thread(target=reader, args=(1, B))]
    ob = threading.Thread(target=observer); ob.start()
    for x in th: x.start()
    for x in th: x.join()
    done.set(); ob.join()
    check(f"{label}: no thread trapped", not errs, "; ".join(errs[:2]))
    check(f"{label}: every read of both threads equals Python's s[k] (and the char at the count is not-found)",
          not (bad[0] or bad[1]), f"{len(sets[0])+len(sets[1])} reads; bad {bad[0][:2]} {bad[1][:2]}")
    cnt = A.unbox(A.tcount(A.store, leaf)); cnt2 = B.unbox(B.tcount(B.store, leaf))
    check(f"{label}: count from either instance is {n}", cnt == n and cnt2 == n, f"{cnt} {cnt2}")
    word = ld(leaf + 20) & 0xffffffff
    allseen = seen[0] | seen[1] | seen[2]
    saw3 = 3 in allseen
    if ascii_only:
        check(f"{label}: ASCII leaf: the word is 1, published once (every word seen is 0 or 1)", word == 1 and allseen <= {0, 1}, f"word {word:#x}, seen {sorted(allseen)}")
        return leaf, None, saw3
    cw = (n << 2) | 2
    check(f"{label}: the word is a table (4-aligned, >= 65536), not 0, 1, a class word or 3", word >= 65536 and word % 4 == 0, f"word {word:#x}")
    tag, back, cc, blen = ld(word), ld(word + 4) & 0xffffffff, ld(word + 8), ld(word + 12)
    check(f"{label}: table header: 'cpix', names the leaf, c = {n}, byte length = {len(data)}",
          tag == 0x78697063 and back == leaf and cc == n and blen == len(data), f"tag {tag:#x} back {back:#x} (leaf {leaf:#x}) c {cc} len {blen}")
    want_off = []; acc = 0
    for j in range((n >> 6) + 1):
        want_off.append(acc)      # = len(s[:64 * j].encode("utf-8")), summed one 64-char step at a time
        acc += len(s[64 * j:64 * j + 64].encode("utf-8"))
    got_off = [ld(word + 16 + 4 * j) for j in range((n >> 6) + 1)]
    check(f"{label}: all {len(want_off)} table entries are the byte offsets of chars 0, 64, 128, ... (Python's UTF-8 of the prefix)",
          got_off == want_off, f"first diff {next(((j, g, x) for j, (g, x) in enumerate(zip(got_off, want_off)) if g != x), None)}")
    check(f"{label}: the word was published once: every word either thread or the observer saw is 0, the class word {cw:#x}, 3 or this table",
          allseen <= {0, cw, 3, word}, f"seen {[hex(x) for x in sorted(allseen)]}")
    return leaf, word, saw3

rounds = []
for r in range(ROUNDS):
    n = [40000, 300000, 1500000][r % 3]
    s = "".join(rng.choices(ALPHA, weights=[3, 3, 3, 2], k=n))
    rounds.append(run_round(f"round {r} multi-byte {n:,} chars", s, False) + (n,))
for r in range(3):
    n = [20000, 400000, 1100000][r]
    s = "".join(rng.choices("abcdefghij", k=n))
    rounds.append(run_round(f"ascii round {r} {n:,} chars", s, True) + (n,))

# exactly one table per leaf: scan the whole memory for 'cpix' + the leaf's address (a second table would still hold its bytes)
size = mem.data_len()
img = ctypes.string_at(base(), size)
for i, (leaf, word, saw3, n) in enumerate(rounds):
    pat = b"cpix" + struct.pack("<I", leaf)
    hits = []; at = img.find(pat)
    while at >= 0: hits.append(at); at = img.find(pat, at + 1)
    if word is None:
        check(f"leaf {i} (ASCII, {n:,} chars): no table in the slab", not hits, f"{len(hits)} hits")
    else:
        check(f"leaf {i} (multi-byte, {n:,} chars): exactly one table in the slab, at the published word", hits == [word], f"hits {[hex(x) for x in hits]}, word {word:#x}")
print(f"INFO {sum(1 for x in rounds if x[2])} of {len(rounds)} rounds had a thread see the word at 3 (the table being built by the other thread while it read)")
print("STRING-INDEX-RACE " + ("PASS" if ok_all else "FAIL"))
sys.exit(0 if ok_all else 1)
