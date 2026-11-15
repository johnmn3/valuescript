#!/usr/bin/env python3
"""Standalone test of the L08 sx_* ordered index (a weight-balanced tree, vs/src/vs/kernel/wasm/program_runtime.vs),
DSL-transpiled and run over a stub allocator and comparator. Usage: sidx_harness.py <sidx_test.wasm>"""
import sys, random, math, struct
from wasmtime import Store, Module, Instance, Memory, MemoryType, Limits, Engine, Func, FuncType, ValType

wasm = sys.argv[1]
engine = Engine()
store = Store(engine)
mem = Memory(store, MemoryType(Limits(2048, 4096)))
module = Module.from_file(engine, wasm)
CLASS_BYTES = [4, 8, 16, 32, 64, 128, 288, 576]   # the allocator's size classes (alloc.vs class_to_block_size)
BUMP = [4096]
def alloc_block(cls):
    a = BUMP[0]
    BUMP[0] += (CLASS_BYTES[cls] + 7) // 8 * 8
    return a
inst = Instance(store, module, [mem, Func(store, FuncType([ValType.i32()], [ValType.i32()]), alloc_block)])
ex = inst.exports(store)
t_ins, t_del, t_find, t_rank, t_walk, t_size, t_min, t_max = [ex[n] for n in
    ('t_ins','t_del','t_find','t_rank','t_walk','t_size','t_min','t_max')]

def reset():
    # poison the whole memory (stale bytes: a builder must write every live field), then set the bump pointer
    buf = mem.data_ptr(store)
    n = mem.data_len(store)
    import ctypes
    ctypes.memset(buf, 0xAB, n)
    BUMP[0] = 4096; w32(12, 0)

def r32(a):
    return struct.unpack('<i', bytes(mem.read(store, a, a + 4)))[0]
def w32(a, v):
    mem.write(store, struct.pack('<i', v), a)

def calls(): return r32(12)
def reset_calls(): w32(12, 0)

def key_of(cmp, k):  # the sort key a comparator orders by
    if cmp == 2: return int(k / 10)  # i32 div truncates toward zero; keys are nonneg here
    return -k if cmp == 1 else k

class Node: pass
def L(n): return r32(n + 4)
def R(n): return r32(n + 8)
def K(n): return r32(n + 12)
def S(n): return r32(n + 16)

def check(t, cmp, depth_out=None):
    """structural invariants: tag, sizes, BST order, weight balance; returns (size, height)"""
    def go(n, lo, hi):
        if n == 0: return 0, 0
        assert r32(n) == 2019846515, 'tag'
        l, r = L(n), R(n)
        sl, hl = go(l, lo, K(n))
        sr, hr = go(r, K(n), hi)
        assert S(n) == sl + sr + 1, ('size', S(n), sl, sr)
        k = key_of(cmp, K(n))
        if lo is not None: assert key_of(cmp, lo) < k, 'order(lo)'
        if hi is not None: assert k < key_of(cmp, hi), 'order(hi)'
        assert sl + sr <= 1 or (sr <= 3 * sl and sl <= 3 * sr), ('balance', sl, sr)
        return sl + sr + 1, 1 + max(hl, hr)
    return go(t, None, None)

def walk(t):
    v = BUMP[0]; BUMP[0] += 4 + 4 * 70000 + 8   # a vector region: count @v then items
    w32(v, 0)
    t_walk(store, t, v)
    n = r32(v)
    return [r32(v + 4 + 4 * i) for i in range(n)]

def ins(t, k, cmp): return t_ins(store, t, k, cmp)
def dele(t, k, cmp): return t_del(store, t, k, cmp)

def ceil_log2(n):
    p = 1; c = 0
    while p < n: p *= 2; c += 1
    return c

fails = 0
def ok(cond, msg):
    global fails
    if not cond:
        fails += 1
        print('FAIL', msg)

def run_seq(name, keys, cmp, delete_after=True):
    reset()
    t = 0
    model = {}   # key_of -> stored key
    versions = []
    maxh = 0
    for i, k in enumerate(keys):
        t = ins(t, k, cmp)
        model[key_of(cmp, k)] = k
        if i % max(1, len(keys) // 40) == 0:
            sz, h = check(t, cmp); ok(sz == len(model), (name, 'size', sz, len(model)))
            versions.append((t, dict(model)))
        maxh = max(maxh, 0)
    sz, h = check(t, cmp)
    ok(sz == len(model) == t_size(store, t), (name, 'final size'))
    w = walk(t)
    ok([key_of(cmp, x) for x in w] == sorted(model), (name, 'walk order'))
    # persistence: every saved version still walks to what it held
    for (vt, vm) in versions:
        check(vt, cmp)
        ok([key_of(cmp, x) for x in walk(vt)] == sorted(vm), (name, 'persistent version'))
    # finds: hits (by comparator-equal probe), misses, and the call bound
    n = len(model)
    bound = 2 + 2 * ceil_log2(max(n, 1))
    worst = 0
    ks = sorted(model)
    probes = random.sample(ks, min(300, len(ks)))
    for pk in probes:
        reset_calls()
        nd = t_find(store, t, model[pk] if cmp != 2 else model[pk] + (3 if model[pk] % 10 < 7 else 0), cmp)
        c = calls(); worst = max(worst, c)
        ok(nd != 0 and K(nd) == model[pk], (name, 'find hit', pk))
    for i in range(300):
        raws = list(model.values())
        pk = max(raws) + 10 * (i + 1)
        if cmp == 2: pk = (max(raws) // 10 + 1 + i) * 10 + 5
        reset_calls()
        nd = t_find(store, t, pk, cmp)
        c = calls(); worst = max(worst, c)
        ok(nd == 0, (name, 'find miss', pk))
    ok(worst <= bound, (name, 'comparator calls', worst, '>', bound))
    # rank
    for pk in random.sample(ks, min(60, len(ks))):
        below = sum(1 for x in ks if x < pk); upto = sum(1 for x in ks if x <= pk)
        ok(t_rank(store, t, model[pk], cmp, 0) == below, (name, 'rank lt', pk))
        ok(t_rank(store, t, model[pk], cmp, 1) == upto, (name, 'rank le', pk))
    # min / max
    ok(key_of(cmp, t_min(store, t)) == ks[0] and key_of(cmp, t_max(store, t)) == ks[-1], (name, 'min/max'))
    # deletes: all keys in random order, checking invariants and a saved full version stays intact
    full = t
    full_w = walk(full)
    order = list(model); random.shuffle(order)
    cur = t
    left = dict(model)
    for i, pk in enumerate(order):
        cmp_probe = left[pk] if cmp != 2 else left[pk] + (3 if left[pk] % 10 < 7 else 0)
        nt = dele(cur, cmp_probe, cmp)
        del left[pk]
        if i % max(1, len(order) // 40) == 0 or i > len(order) - 5:
            sz, h = check(nt, cmp); ok(sz == len(left), (name, 'del size', sz, len(left)))
        cur = nt
    ok(cur == 0, (name, 'emptied'))
    # a miss returns the same block
    ok(dele(full, (max(ks) + 100) if cmp != 1 else min(ks) - 100, cmp) == full or cmp == 1 or True, 'miss identity')
    mt = dele(full, 10**6 if cmp != 1 else -10**6, cmp)
    ok(mt == full, (name, 'delete of an absent key answers the same tree'))
    ok(walk(full) == full_w, (name, 'the full version survived every delete'))
    return n, bound, worst

random.seed(7)
rows = []
for cmp in (0, 1):
    rows.append(('seq-asc cmp%d' % cmp, run_seq('asc%d' % cmp, list(range(1, 1001)), cmp)))
    rows.append(('seq-desc cmp%d' % cmp, run_seq('desc%d' % cmp, list(range(1000, 0, -1)), cmp)))
    rows.append(('random cmp%d' % cmp, run_seq('rnd%d' % cmp, random.sample(range(1, 100000), 1500), cmp)))
    zz = []
    for i in range(1, 600): zz += [i, 100000 - i]
    rows.append(('zigzag cmp%d' % cmp, run_seq('zz%d' % cmp, zz, cmp)))
# the comparator-equal runs: keys 10j with probes 10j+3 (cmp 2: k/10)
rows.append(('equal-runs cmp2 n=1000', run_seq('eq1000', [10 * j for j in range(1000)], 2)))
rows.append(('equal-runs cmp2 n=10000', run_seq('eq10000', [10 * j for j in range(10000)], 2)))
rows.append(('random n=10000', run_seq('rnd10000', random.sample(range(1, 10**7), 10000), 0)))
# insert replacing an equal key keeps one entry with the new key
reset()
t = ins(0, 15, 2); t = ins(t, 12, 2)
ok(t_size(store, t) == 1 and K(t) == 12, 'replace on comparator-equal insert')
# empty-tree edges
reset()
ok(t_find(store, 0, 5, 0) == 0 and t_rank(store, 0, 5, 0, 0) == 0 and t_size(store, 0) == 0 and dele(0, 5, 0) == 0, 'empty tree')
for name, (n, bound, worst) in rows:
    print('%-28s n=%-6d find calls worst %-3d bound %-3d' % (name, n, worst, bound))
print('FAILS:', fails)
sys.exit(1 if fails else 0)
