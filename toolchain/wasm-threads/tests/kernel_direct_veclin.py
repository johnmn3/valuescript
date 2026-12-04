#!/usr/bin/env python3
"""L06 round 4 kernel-direct: the linear conj on a thread whose id is not 0 (tooling, not product code).

python `wasmtime` over kernel.wasm alone (the harness of vs/test-xfail/retirement-epochs/kernel_direct.py), one shared memory, one
instance. vec.vs's vec_conj_lin is the append every program's builder accumulator ends in (program_runtime.vs $vjl <- rt-accvec: `vec`,
`mapv`, `filterv`, every engine chunk fn). Its owner guard USED TO stamp the root's pad (+269) with the instance's
VEC_CURRENT_THREAD_ID and the full-tail adoption's payload copy erased the stamp (the L06 round 4 red these checks pinned). Since Act 5
Phase 1 (THE TRANSIENT OWNER PROTOCOL, tally.vs tally_linear_guard) nothing is stamped: the guard compares the root's PAGE OWNER with
the instance's ALLOCATOR id, so a thread "id" here is the allocator id the hosts publish (alloc_set_current_thread_id; 0 = none: the
shared owner-0 pages), and the pad reads 0 after every push.

  t0   control: id 0, 2,100 linear pushes (the first 32 fill the tail, then the adoption path at 33, 65, ..., then the first trie growth):
       no trap, the same root every push, the pad reads 0
  t1   id 1: the 33rd push does not trap
  t2   id 1: 2,100 pushes, the same root every push, the pad reads 0 after every push that crossed a full tail (33, 65, 1057)
  t3   id 2: the same build (a second worker's id)
  t4   content: the root SHA of the id-1 build equals the id-0 build's (no stamp: a worker-built vector is the same value as the
       identical main-built one), and the counts agree

The second face (L04 round 5's finding, `vec_conj_lin leaves ~4 KB unreachable garbage per 32-element build`): the linear conj left two kinds of
block allocated and unreachable, which no retire can free because nothing reaches them. (a) every capacity move of the tail leaf (1 -> 2 -> 5 -> 11 -> 32
slots: four leaves of classes 7, 8, 10, 12 = 6,208 B per 32-element build) dropped the old leaf; (b) every full-tail adoption (the 33rd element, 65th, ...)
copied the persistent root's payload over the linear root and left the persistent root block (class 8, 832 B) allocated. MEASURED here with the allocator's
own per-class tracker (alloc.vs alloc_track_start / alloc_track_stop: one allocation and one free counter per size class): build, free every block the
finished vector REACHES (the whole structure by retire_tree_collect; the elements are one shared pool the program owns), and what the tracker still shows
allocated is exactly the unreachable garbage, by class.

  t5   the build size the engine's chunk functions reach: id 1 and id 0, 4,097 and 33,000 pushes (past the second trie growth at 1,057 and the third at 32,801),
       no trap, equal count, and the same root SHA on both ids
  g0   control: a clean persistent chain of 32 (vec_conj_off, each intermediate freed by retire_tree_diff_free, the compiler's mode-2 free) nets 0
       in every class -- the instrument reads a clean build as clean
  g1   32 elements, id 0 and id 1: net 0 in every class (the leaf capacity moves)
  g2   33, 64 and 96 elements, id 0 and id 1: net 0 (the adoptions: the first fills the trie with the old tail, the second grows it to an interior; 96 is the
       last size before a push_tail clones an interior)
  g3   1,000 builds of 32 elements: the slab does not grow (regions after a warm first build; the L04 round-5 reading was +4)
  g4   integrity: two builds pushed ALTERNATELY (every capacity move and adoption of one between pushes of the other) to 2,100 elements on id 1, then every
       class the frees touched allocated and scribbled over (a block freed while the vector still reaches it is handed out by the next allocation of its class),
       then every element read back through the trie and the root SHA equal to an id-0 build's
  g5   the garbage a DEEPER adoption leaves (push_tail clones an interior node and the old one is dropped; 97 elements on), a PASS/FAIL BOUND since
       L06-INTERIOR: id 0 at 97, 100 and 2,100 elements and id 1 at 2,100, every reachable block freed, the unreachable bytes <= G5_MARGIN (0 B: every
       interior node an adoption clones away is freed by the adoption). Over the kernel that did not carry the ownership marker the lines read
       10,240 / 10,240 / 952,320 B (1 / 1 / 93 class-14 nodes) and FAIL
  g6   the marker discriminates: a root that is NOT the linear construction's own keeps its nodes. A persistent 1,088-element vector P (shift 10, full
       tail), Q = vec_pop(P) shares P's whole trie; two linear pushes onto Q take a deeper adoption whose push_tail path IS P's right spine. Every class
       is then allocated and scribbled over and P reads back whole (an adoption that freed the spine of a root it did not build would hand P's nodes
       to the scribblers)
  g7   the marker's own value and its initialisation (rule 12): every vec root allocation initialises the owner-marker cell (VEC_LIN_OFF, +792, the four bytes
       after the metadata slot @788) to 0 -- vec_create and the persistent writers' roots and the transient's root read 0 although the class-8 blocks
       they reuse were filled with 0xFF and freed first -- and a root the linear conj starts (the first push onto an empty root) reads 1

  g8   the metadata slot's initialisation (L06-r2, rule 12): a vec root's metadata cell (+788, VEC_META_OFF) reads 0 on EVERY root builder although the class-8 blocks
       they reuse were filled with 0xFF and freed first. vec_create and the persistent writers' roots did; vec_transient and vec_transient_of allocate the root
       without init_vec_root_block and left the cell as the block's last tenant had it (-1 here), which retire.vs root_meta reads as a metadata pointer on the
       persistent vector `persistent!` makes of them. PASS/FAIL per builder: over 91f72aef the two transient builders read [-1, -1, -1, -1] and FAIL

  from_slots  (U2.0 K6, c-speed unit 2; run ONLY when named, so the default run's exit code is unchanged; named alone, the exit is 0 only on its GREEN) vec.vs's
       `vec_from_slots`, the vector built from n element slots in one call (PLAN.md §3 Unit 2 table: vec.vs). Prints `RESULT from_slots RED|GREEN|NOT-YET
       <what>`: NOT-YET naming the export while kernel.wasm has none. While it is missing a CONTROL line shows the harness reading the vec_conj_off chain
       of 413 and 10,000 as canonical (vec_check_canonical = 0). GREEN needs: count n, every element reads back, vec_check_canonical = 0, root SHA = the
       chain's (the digest at +32, EXTCID_SHA_OFF; ROOT_SHA_OFF's 80 is EXTCID_SPEC_ID_OFF, zero in every vector). The signature (U2.1 K6d):
       vec_from_slots(slots, n), n consecutive 64-B element slots as slot_store writes them (from_slots_call).

usage: kernel_direct_veclin.py [<kernel.wasm>] [t0 t1 g0 ... from_slots]   (default: the tree's kernel.wasm, every check except from_slots)
Prints PASS/FAIL per check and `KERNEL-VEC-LIN: n/m PASS`; exit 0 only when every check passes."""
import ctypes, importlib.util, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
KDIR = os.path.normpath(os.path.join(HERE, "..", "..", "..", "src", "vs", "kernel", "wasm"))
spec = importlib.util.spec_from_file_location("kd", os.path.join(HERE, "..", "..", "..", "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(spec); spec.loader.exec_module(kd)

VEC_PAD_OFF = 269          # vec.vs VEC_PAD_OFF (the owner stamp's cell before Act 5 Phase 1): 0 on every root
VEC_META_OFF = 788         # root-block metadata slot (vec.vs: 0 = none; retire.vs root_meta reads it as a pointer)
VEC_LIN_OFF = 792          # root-block cell past the metadata slot (788): 1 = every node under this root was made by the linear conj (vec.vs; rule 12: 0 on every other root)
G5_MARGIN = 0              # bytes of unreachable garbage a deeper adoption may leave (L06-INTERIOR): none
ROOT_SHA_OFF = 80          # a sealed block's SHA-256 (eve.vs; kernel_direct_seals.py reads children's the same way)
N = 2100
crossings = (33, 65, 1057)


counts = [0, 0]            # checks run, checks passed


def check(name, cond, detail=""):
    counts[0] += 1
    counts[1] += 1 if cond else 0
    kd.check(name, cond, detail)


def sha(k, root): return ctypes.string_at(k.base() + root + ROOT_SHA_OFF, 32)


def set_id(k, tid):
    """the instance's allocator id, as a host publishes it (the linear conj's guard reads it against the root's page owner)"""
    if k.f("alloc_current_thread_id") != tid: k.f("alloc_set_current_thread_id", tid)


def push_run(k, tid, n, stamps=()):
    """n linear pushes on allocator id `tid`; (root, None) on success, (root, i) when push i (1-based) trapped; `stamps` are pushes whose
    pad is read back (the cell the owner stamp held before Act 5 Phase 1), answered as {push: pad}"""
    set_id(k, tid)
    root = k.f("vec_create")
    seen = {}
    for i in range(1, n + 1):
        try:
            r = k.f("vec_conj_lin", root, k.box(i))
        except Exception as e:      # wasmtime.Trap
            return root, i, seen, str(e).strip().splitlines()[-1]
        if r != root:
            return root, i, seen, f"answered a different root {r}"
        if i in stamps: seen[i] = k.ld(root + VEC_PAD_OFF)
    return root, None, seen, None


CLS_BYTES = [4, 8, 16, 32, 64, 128, 288, 576, 832, 1088, 1600, 2112, 3200, 4224, 10240]   # alloc.vs class_to_block_size, classes 0-14


def regions(k): return k.ld(0)                          # the header's region count (rq_direct.py regions)


def structure_blocks(k, v):
    """every block the vector v reaches except its elements (retire_tree_collect against a root that reaches nothing: W.blocks of kernel_direct.py)"""
    buf = k.f("alloc_block", 14)
    n = k.f("retire_tree_collect", v, 5, buf, 2560)
    r = [k.ld(buf + 4 * i) for i in range(n)]
    k.f("free_block_off", buf)
    return r


def tracker_start(k):
    """arm the allocator's per-class counters; the result buffer is taken first, so it is not counted"""
    out = k.f("alloc_block", 5)
    assert out > 0 and k.f("alloc_track_start") > 0
    return out


def tracker_stop(k, out):
    """(allocations, frees) per class 0-14 since tracker_start"""
    k.f("alloc_track_stop", out)
    a = [k.ld(out + 4 * i) for i in range(15)]
    f = [k.ld(out + 64 + 4 * i) for i in range(15)]
    k.f("free_block_off", out)
    return a, f


def net_garbage(a, f):
    """{class: blocks allocated and never freed} and their bytes"""
    net = {c: a[c] - f[c] for c in range(15) if a[c] != f[c]}
    return net, sum(n * CLS_BYTES[c] for c, n in net.items())


def lin_build(k, tid, n, pool):
    set_id(k, tid)
    v = k.f("vec_create")
    for i in range(n):
        r = k.f("vec_conj_lin", v, pool[i])
        assert r == v, f"push {i + 1} answered {r}, not the root {v}"
    return v


def measure(path, tid, n, builds=1, clean=False):
    """`builds` builds of n elements, each followed by freeing every block it reaches; (unreachable garbage per build in bytes, by class, regions grown
    after the first build, blocks freed per build). Raises on a trap: the caller reads that as the red it is."""
    k = kd.fresh(path)
    pool = [k.box(i) for i in range(n)]
    out = tracker_start(k)
    reg0 = None
    freed = 0
    for b in range(builds):
        if clean:                                       # the compiler's own mode-2 chain: every intermediate freed as it is replaced
            v = k.f("vec_create")
            for i in range(n):
                nv = k.f("vec_conj_off", v, pool[i]); k.f("retire_tree_diff_free", v, nv); v = nv
        else:
            v = lin_build(k, tid, n, pool)
        bl = structure_blocks(k, v)
        freed = len(bl)
        for x in bl: assert k.f("free_block_off", x) == 1, f"a reachable block {x} would not free (double free?)"
        if b == 0: reg0 = regions(k)
    a, f = tracker_stop(k, out)
    net, nbytes = net_garbage(a, f)
    return nbytes / builds, {c: m / builds for c, m in net.items()}, regions(k) - reg0, freed


def guarded(name, fn):
    try:
        return fn()
    except Exception as e:
        return ("TRAP", str(e).strip().splitlines()[-1] if str(e).strip() else repr(e))


def g_checks(path, want):
    if want("g0"):
        g, net, dreg, nb = measure(path, 0, 32, 20, clean=True)
        check("g0: control: a clean persistent chain of 32 (mode-2 freed) leaves no unreachable block in any class (20 builds)",
              g == 0, f"{g} B per build {net}; {nb} reachable blocks freed per build")
    if want("g1"):
        for tid in (0, 1):
            r = guarded("g1", lambda: measure(path, tid, 32, 1))
            bad = r[0] == "TRAP"
            check(f"g1: id {tid}: one 32-element build, every reachable block freed: no unreachable block is left in any class",
                  not bad and r[0] == 0, f"trapped: {r[1]}" if bad else f"{r[0]:.0f} B unreachable, by class {r[1]}")
    if want("g2"):
        for tid in (0, 1):
            for n in (33, 64, 96):
                r = guarded("g2", lambda: measure(path, tid, n, 1))
                bad = r[0] == "TRAP"
                check(f"g2: id {tid}: one {n}-element build (the adoption path), every reachable block freed: no unreachable block is left",
                      not bad and r[0] == 0, f"trapped: {r[1]}" if bad else f"{r[0]:.0f} B unreachable, by class {r[1]}")
    if want("g3"):
        r = guarded("g3", lambda: measure(path, 0, 32, 1000))
        bad = r[0] == "TRAP"
        check("g3: 1,000 builds of 32 elements, every reachable block freed: the slab grows by 0 regions after the first build (L04 round 5 read +4)",
              not bad and r[2] == 0, f"trapped: {r[1]}" if bad else f"+{r[2]} regions; {r[0]:.0f} B unreachable per build {r[1]}")
    if want("g4"):
        integrity(path)
    if want("g5"):
        for tid, n in ((0, 97), (0, 100), (0, 2100), (1, 2100)):
            r = guarded("g5", lambda: measure(path, tid, n, 1))
            bad = r[0] == "TRAP"
            check(f"g5: id {tid}, {n} elements, every reachable block freed: the cloned-away interior nodes of the deeper adoptions leave <= {G5_MARGIN} B unreachable",
                  not bad and r[0] <= G5_MARGIN,
                  f"trapped: {r[1]}" if bad else f"{r[0]:.0f} B unreachable by class {r[1]} (class 14 = 10,240 B per interior node a deeper adoption cloned away)")
    if want("g6"):
        shared_trie(path)
    if want("g7"):
        marker_cell(path)
    if want("g8"):
        meta_cell(path)


def read_back(k, v, pool, n):
    """every element through the trie: vec_nth_off equals the pool's block"""
    for i in range(n):
        if k.f("vec_nth_off", v, i) != pool[i]: return i
    return None


def integrity(path):
    n = 2100
    kc = kd.fresh(path)
    pc = [kc.box(i) for i in range(n)]
    ctl = lin_build(kc, 0, n, pc)
    ctl_sha = sha(kc, ctl)
    k = kd.fresh(path)
    pool = [k.box(i) for i in range(n)]
    set_id(k, 1)
    try:
        a = k.f("vec_create"); b = k.f("vec_create")
        for i in range(n):                              # alternately: each one's leaf moves and adoptions fall between the other's pushes
            assert k.f("vec_conj_lin", a, pool[i]) == a
            assert k.f("vec_conj_lin", b, pool[n - 1 - i]) == b
    except Exception as e:
        check("g4: two builds pushed alternately to 2,100 elements on id 1 complete", False, str(e).strip().splitlines()[-1] if str(e).strip() else repr(e))
        return
    # every class the build touched, taken again and scribbled: a block freed under a live vector is handed out here
    taken = []
    for c in (7, 8, 9, 10, 11, 12, 13, 14):
        for _ in range(60):
            blk = k.f("alloc_block", c)
            if blk > 0:
                ctypes.memset(k.base() + blk, 0xA5, CLS_BYTES[c]); taken.append(blk)
    bad_a = read_back(k, a, pool, n)
    bad_b = read_back(k, b, [pool[n - 1 - i] for i in range(n)], n)
    check("g4: after every class is allocated and scribbled over, both vectors read back whole through the trie (no block a vector reaches was freed)",
          bad_a is None and bad_b is None, f"first wrong element: a {bad_a}, b {bad_b}; {len(taken)} scribbled blocks")
    check("g4: the vector's root SHA is the id-0 build's (counts equal)", sha(k, a) == ctl_sha and k.f("vec_count", a) == k.f("vec_count", b) == n,
          f"{sha(k, a).hex()[:16]} vs {ctl_sha.hex()[:16]}")


def scribble(k, classes=(7, 8, 9, 10, 11, 12, 13, 14), each=60):
    """every class taken again and scribbled over: a block freed under a live vector is handed out here"""
    taken = []
    for c in classes:
        for _ in range(each):
            blk = k.f("alloc_block", c)
            if blk > 0:
                ctypes.memset(k.base() + blk, 0xA5, CLS_BYTES[c]); taken.append(blk)
    return taken


def shared_trie(path):
    """g6: P (persistent, 1,088 elements = 1,056 in the trie at shift 10 + a full tail) and Q = vec_pop(P), which shares P's trie. Two linear pushes onto Q
    (the first fills Q's own cloned tail, the second is a full-tail adoption whose push_tail path is P's right spine). Q was not built by the linear conj,
    so its marker is 0 and the adoption frees nothing: P still reads back whole after every class is scribbled over."""
    n = 1088
    k = kd.fresh(path)
    pool = [k.box(i) for i in range(n + 4)]
    try:
        p = k.f("vec_create")
        for i in range(n): p = k.f("vec_conj_off", p, pool[i])
        q = k.f("vec_pop", p)
        q_marker = k.ld(q + VEC_LIN_OFF)
        for i in range(2): assert k.f("vec_conj_lin", q, pool[n + i]) == q
    except Exception as e:
        check("g6: a deeper adoption onto a vector that shares a persistent vector's trie completes", False, str(e).strip().splitlines()[-1] if str(e).strip() else repr(e))
        return
    taken = scribble(k)
    bad_p = read_back(k, p, pool, n)
    qpool = pool[:n - 1] + [pool[n], pool[n + 1]]
    bad_q = read_back(k, q, qpool, n + 1)
    check("g6: the persistent vector whose trie the linear conj's deeper adoption pushed through (a root it did not build, marker 0) reads back whole after every class is scribbled over",
          bad_p is None and bad_q is None and q_marker == 0 and k.f("vec_count", p) == n and k.f("vec_count", q) == n + 1,
          f"first wrong element: P {bad_p}, Q {bad_q}; Q's marker {q_marker}; {len(taken)} scribbled blocks")


def marker_cell(path):
    """g7: class-8 blocks filled with 0xFF and freed, then every kind of vec root allocated until it lands on one of them: its marker cell must read 0
    (initialised by the builder, rule 12), and 1 only on a root the linear conj started. A kind that never reached a dirty block is a FAIL (vacuous)."""
    k = kd.fresh(path)
    blocks = []
    for _ in range(3000):                              # past two pages of class 8: the allocator's next-fit cursor reaches dirty, freed blocks
        b = k.f("alloc_block", 8); assert b > 0, b
        ctypes.memset(k.base() + b, 0xFF, CLS_BYTES[8]); blocks.append(b)
    for b in blocks: assert k.f("free_block_off", b) == 1
    dirty = set(blocks)
    pool = [k.box(i) for i in range(40)]
    base = k.f("vec_create")
    base = k.f("vec_conj_off", base, pool[0])           # a persistent one-element vector: its conj is a fresh root every time
    kinds = {"vec_create": lambda: k.f("vec_create"),
             "vec_conj_off root": lambda: k.f("vec_conj_off", base, pool[1]),
             "vec_transient root": lambda: k.f("vec_transient", 0)}
    seen = {}
    for name, make in kinds.items():
        marks = []
        for _ in range(1500):
            r = make()
            assert r > 0, (name, r)
            if r in dirty: marks.append(k.ld(r + VEC_LIN_OFF))
            if len(marks) >= 8: break
        seen[name] = marks
    check("g7: persistent roots (vec_create, vec_conj_off's) and a transient's root that landed on a dirty freed block (0xFF) read marker 0",
          all(len(m) >= 1 and set(m) == {0} for m in seen.values()), {n: (len(m), sorted(set(m))) for n, m in seen.items()})
    lin = k.f("vec_create")
    set_id(k, 0)
    for i in range(40): assert k.f("vec_conj_lin", lin, pool[i]) == lin
    other = k.f("vec_create")
    check("g7: a root the linear conj built (the first push onto an empty root, 40 pushes, one adoption) reads marker 1; an untouched persistent root reads 0",
          k.ld(lin + VEC_LIN_OFF) == 1 and k.ld(other + VEC_LIN_OFF) == 0 and k.f("vec_count", lin) == 40,
          f"lin {k.ld(lin + VEC_LIN_OFF)}, other {k.ld(other + VEC_LIN_OFF)}")


def meta_cell(path):
    """g8: class-8 blocks filled with 0xFF and freed, then every kind of vec root allocated until it lands on one of them: its metadata cell (+788) must read 0
    (the builder owns every field, rule 12). A kind that never reached a dirty block is a FAIL (vacuous)."""
    k = kd.fresh(path)
    blocks = []
    for _ in range(3000):
        b = k.f("alloc_block", 8); assert b > 0, b
        ctypes.memset(k.base() + b, 0xFF, CLS_BYTES[8]); blocks.append(b)
    for b in blocks: assert k.f("free_block_off", b) == 1
    dirty = set(blocks)
    pool = [k.box(i) for i in range(40)]
    base = k.f("vec_create")
    for i in range(3): base = k.f("vec_conj_off", base, pool[i])      # a persistent three-element vector: the source of a transient clone
    kinds = {"vec_create": lambda: k.f("vec_create"),
             "vec_conj_off root": lambda: k.f("vec_conj_off", base, pool[3]),
             "vec_transient root": lambda: k.f("vec_transient", 0),
             "vec_transient_of root": lambda: k.f("vec_transient_of", base, 0)}
    seen = {}
    for name, make in kinds.items():
        marks = []
        for _ in range(1500):
            r = make()
            assert r > 0, (name, r)
            if r in dirty: marks.append(k.ld(r + VEC_META_OFF))
            if len(marks) >= 8: break
        seen[name] = marks
    for name, marks in seen.items():
        check(f"g8: {name}: the metadata cell (+788) of a root that landed on a dirty freed block (0xFF) reads 0",
              len(marks) >= 1 and set(marks) == {0}, f"{len(marks)} dirty landings, values {sorted(set(marks))}")


EXTCID_SHA_OFF = 32        # a block's own digest (extcid.vs). from_slots reads it here: ROOT_SHA_OFF (80) is EXTCID_SPEC_ID_OFF, zero in every vector


def own_sha(k, root): return ctypes.string_at(k.base() + root + EXTCID_SHA_OFF, 32)


def from_slots_call(k, pool):
    """the adapter -- vec_from_slots(slots, n) (vec.vs, U2.1 K6d): n element slots, EXTCID_CORE (64) B each, consecutive in slab
    memory, each written by slot_store naming its element's block. Staged here in one class-15 block of a fresh coalescing page
    (64 B a slot: 640,000 B at 10,000): slot_store's room check reads the page class at the slot's region base, which a bare
    claimed region does not carry"""
    n = len(pool)
    page = k.f("alloc_coalesc_page", 0); assert page > 0, page
    buf = k.f("coalesc_alloc_in_page", page, 64 * n); assert buf > 0, buf
    for i, b in enumerate(pool): k.f("slot_store", buf + 64 * i, b)
    return k.f("vec_from_slots", buf, n)


def from_slots(path):
    """RESULT from_slots: see the module docstring. GREEN: at 413 and 10,000 elements the built vector's count is n, every element
    reads back through the trie, vec_check_canonical = 0, and its root digest (+32) equals the vec_conj_off chain's over the same
    element blocks (both roots sealed: write_vec_root seals each)"""
    k = kd.fresh(path)
    try:
        k.ex["vec_from_slots"]; have = True
    except Exception:
        have = False
    rows, bad = [], []
    for n in (413, 10000):
        kc = kd.fresh(path)
        pool = [kc.box(i) for i in range(n)]
        v = kc.f("vec_create")
        for b in pool: v = kc.f("vec_conj_off", v, b)
        print(f"CONTROL from_slots-{n} vec_conj_off chain: vec_check_canonical={kc.f('vec_check_canonical', v)} count={kc.f('vec_count', v)} "
              f"unreadable_from={read_back(kc, v, pool, n)} sha={own_sha(kc, v).hex()[:16]}", flush=True)
        if not have: continue
        try:
            r = from_slots_call(kc, pool)
        except Exception as e:
            bad.append(f"{n}: vec_from_slots raised {(str(e).strip().splitlines() or [repr(e)])[-1][:160]}"); continue
        if r <= 0:
            bad.append(f"{n}: vec_from_slots answered {r}"); continue
        cc, cnt, unread = kc.f("vec_check_canonical", r), kc.f("vec_count", r), read_back(kc, r, pool, n)
        same = own_sha(kc, r) == own_sha(kc, v) and own_sha(kc, r) != bytes(32)
        rows.append(f"{n}: count {cnt}, unreadable_from {unread}, vec_check_canonical {cc}, sha {own_sha(kc, r).hex()[:16]} == chain's {same}")
        if cnt != n or unread is not None or cc != 0 or not same: bad.append(rows[-1])
    if not have:
        print("RESULT from_slots NOT-YET kernel.wasm does not export `vec_from_slots` (vec.vs has no vec_from_slots; PLAN.md §3 Unit 2 table: vec.vs)", flush=True)
        return None
    print("RESULT from_slots %s %s" % ("RED" if bad else "GREEN", "; ".join(bad or rows)), flush=True)
    return not bad


FROM_SLOTS = {}             # the from_slots verdict: None NOT-YET, True GREEN, False RED


def run(path, only):
    want = lambda n: not only or n in only
    if "from_slots" in only:
        FROM_SLOTS["v"] = from_slots(path)
        only = only - {"from_slots"}
        if not only: return
    k = kd.fresh(path)
    r0, bad0, seen0, why0 = push_run(k, 0, N, stamps=(1, 32) + crossings)
    if want("t0"):
        check("t0: id 0 (no allocator id): 2,100 linear pushes, no trap, the same root every push, the pad reads 0",
                 bad0 is None and set(seen0.values()) == {0}, f"trapped at push {bad0}: {why0}" if bad0 else f"pads {seen0}")
    k1 = kd.fresh(path)
    r1, bad1, seen1, why1 = push_run(k1, 1, 33)
    if want("t1"):
        check("t1: id 1 (a worker): the 33rd linear push (the first full-tail adoption) does not trap", bad1 is None,
                 f"trapped at push {bad1}: {why1}" if bad1 else "33 pushes ok")
    k2 = kd.fresh(path)
    r2, bad2, seen2, why2 = push_run(k2, 1, N, stamps=(1, 32) + crossings)
    if want("t2"):
        check("t2: id 1: 2,100 pushes, the same root every push, the pad reads 0 after every adoption (pushes 33, 65, 1057): no stamp",
                 bad2 is None and set(seen2.values()) == {0}, f"trapped at push {bad2}: {why2}" if bad2 else f"pads {seen2}")
    k3 = kd.fresh(path)
    r3, bad3, seen3, why3 = push_run(k3, 2, N, stamps=crossings)
    if want("t3"):
        check("t3: id 2 (a second worker): the same build, no trap, the pad reads 0",
                 bad3 is None and set(seen3.values()) == {0}, f"trapped at push {bad3}: {why3}" if bad3 else f"pads {seen3}")
    if want("t4"):
        # one instance, the id switched between the two builds: same kernel, same slab, element blocks content-addressed
        k4 = kd.fresh(path)
        ra, bada, _, whya = push_run(k4, 0, N)
        rb, badb, _, whyb = push_run(k4, 1, N)
        ok = bada is None and badb is None
        check("t4: the id-1 build is the id-0 build's value: equal root SHA, equal count",
                 ok and sha(k4, ra) == sha(k4, rb) and k4.f("vec_count", ra) == k4.f("vec_count", rb) == N,
                 f"id 0 trapped at {bada}, id 1 trapped at {badb}: {whyb}" if not ok else sha(k4, ra).hex()[:16])
    if want("t5"):
        for n in (4097, 33000):
            pk = kd.fresh(path)
            pl = [pk.box(i) for i in range(n)]
            try:
                ra = lin_build(pk, 0, n, pl); rb = lin_build(pk, 1, n, pl)
                ok = pk.f("vec_count", ra) == pk.f("vec_count", rb) == n and sha(pk, ra) == sha(pk, rb)
                bad = read_back(pk, rb, pl, n) if ok else -1
                check(f"t5: id 1: {n} linear pushes (a worker chunk's build), no trap, count {n}, root SHA equal to the id-0 build's, every element reads back",
                      ok and bad is None, f"sha {sha(pk, rb).hex()[:16]}; first wrong element {bad}")
            except Exception as e:
                check(f"t5: id 1: {n} linear pushes, no trap", False, (str(e).strip().splitlines() or [repr(e)])[-1])
    g_checks(path, want)


if __name__ == "__main__":
    args = sys.argv[1:]
    path = args.pop(0) if args and args[0].endswith(".wasm") else os.path.join(KDIR, "kernel.wasm")
    run(path, set(args))
    if set(args) == {"from_slots"}: sys.exit(0 if FROM_SLOTS.get("v") is True else 1)   # exit 0 only on its GREEN
    print(f"KERNEL-VEC-LIN: {counts[1]}/{counts[0]} PASS", flush=True)
    sys.exit(0 if counts[0] and counts[1] == counts[0] else 1)
