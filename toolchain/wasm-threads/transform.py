#!/usr/bin/env python3
"""Transform a VS wasm module for threaded execution (the mesh).

    transform.py <prog.wasm> <prog.names> <out.wasm>

THE MESH. One shared memory, created by the host and imported as env.memory; every OS thread (the hosts: vs/wasm-
threads/mesh.mjs on Node, vs/term/hosts/wasmtime/vs-mesh on wasmtime) instantiates the module over it. Thread 0 runs
`_start`; threads 1..N call the exported `vs_worker_loop`. The transform appends the thread control block's code
(below), rewires the program's own mesh helpers to it, and writes `<out>.tcb.json`, the sidecar both hosts read: the
TCB address is never guessed, it sits above the module's last ACTIVE data segment (every instantiation re-executes the
active data segments into the shared memory, so a TCB inside one is clobbered on every worker spawn).

WORKER INIT (Option B of the scaling design, section 4.2; L05 C3, C4). A worker does NOT replay `_start`:
its program-level state is (a) the shared slab, which main already built, and (b) its own copy of the module's
relocated-leaf globals, the mutable i32 globals only `_start` ever sets. Main PUBLISHES those into the TCB at its first
spawn (every leaf global is set before the first top-level form runs), and a worker ADOPTS them once, on its first
task. A top-level side effect therefore runs once, and a throw in a top-level form is main's throw: the run fails
where it threw, there is no worker init to hang. The adopt checks the image count against the one this module was
transformed with and reports a mismatch as a named error (`vs_worker_loop` answers status 1; the host prints it and
the run fails, rc != 0).

THE TCB (all offsets from TCB_BASE, every word 4-byte aligned; fresh shared memory is zero, so nothing here is zeroed):
    +0   num_workers                +4   shutdown flag (host / vs_mesh_shutdown)
    +8   round-robin counter        +12  globals image state: 0 none, 1 publishing, 2 published
    +16  slot scan cursor           +20  (unused)
    +24  image global count
    +64  per-worker control, MAX_WORKERS x 16 B:  tail (producers' position counter), head (the worker's), load
         (tasks posted to it and not yet through its loop: a round-robin spawn takes the least-loaded worker)
    SLOTS  NSLOTS x 16 B: the state word (+0), the closure (+4), the result (+8)
    QUEUES MAX_WORKERS x QCAP x 8 B: per-worker ring of (seq, handle)
    IMAGE  image-count x 4 B
A SLOT's state word packs generation << 3 | state, so one compare-and-swap tests "this allocation, in this state":
state 0 free, 1 task pending, 2 running, 3 done, 4 thrown, 5 cancelled, 6 signal pending (a bare vfuture / park signal,
no task), 7 reserved (the allocator, or a resolver, is writing the slot). A HANDLE is generation << 16 | slot id: a
stale handle (its slot freed and reused) never matches the word, so poll answers 0 ("freed"), claim, resolve and
cancel answer 0, and nothing acts on another allocation's slot (L13 N1a/N1b, the generation inside the atomic word).
A task's handle is posted to ONE worker's queue (a ring of handles, in order); the worker blocks on the next ring
entry's sequence word and wakes the moment a producer posts it (C1: no ring walk, no polling bound). Signals use slots
but no queue. Allocation takes a free slot with a compare-and-swap 0 -> 7 (never a plain store after a wait, L13's
note); every state change that waiters can act on is followed by notify-all, so no wake-up is lost to notify-one.
"""
import sys, re, subprocess, os, json

REGION_SIZE = 1048576
HEADER_SIZE = 65536
MAX_WORKERS = 64
NSLOTS = 65536            # handle low 16 bits
SLOT_SIZE = 16
QCAP = 1024               # handles queued per worker
QENT = 8
TCB_PAD = 16384           # slack between max data end and the TCB
SNAP_SPARE = 64           # snapshot slots past the module's own mutable globals: the transform's own ($vs_tid, ...)

T_NW, T_SHUT, T_RR, T_IMG, T_CUR, T_IMGN = 0, 4, 8, 12, 16, 24
CTRL = 64
SLOTS = CTRL + MAX_WORKERS * 16
QUEUES = SLOTS + NSLOTS * SLOT_SIZE
IMAGE = QUEUES + MAX_WORKERS * QCAP * QENT

SETTER_EXPORTS = [
    'vec_set_current_thread_id',
    'vec_transient_set_current_thread_id',
    'sarr_set_current_thread_id',
    'alloc_set_current_thread_id',
]


# THE HOOKS: the serial placeholders a program's corpus defines and this transform rewires, by name, to its appended
# primitives -- (wat function, argument count). core.vs and thread.vs define each one AFTER every caller (THE INLINER,
# program_runtime.vs, copies an earlier small same-namespace defn's body into later callers, and a copied placeholder is
# a call no rewire can reach); vs/scripts/check-mesh-hooks pins that order in the sources, inlined_hooks() below in a
# compiled program.
HOOKS = {
    'vs.core/prog-h-mesh-active?': ('$vs_mesh_active', 0),
    'vs.core/prog-h-mesh-init-active?': ('$vs_thread_init_active', 0),
    'vs.core/prog-h-mesh-spawn': ('$vs_vf_spawn_b', 1),
    'vs.core/prog-h-vfuture-slot-poll': ('$vs_vf_poll_b', 1),
    'vs.core/prog-h-vfuture-slot-await': ('$vs_vf_await_b', 2),
    'vs.core/prog-h-vfuture-slot-claim': ('$vs_vf_claim_b', 2),
    'vs.core/prog-h-vfuture-slot-result': ('$vs_vf_result', 1),
    'vs.core/prog-h-vfuture-slot-resolve': ('$vs_vf_resolve_b', 2),
    'vs.core/prog-h-vfuture-slot-cancel': ('$vs_vf_cancel_b', 1),
    'vs.core/prog-h-signal-new': ('$vs_vf_signal_b', 0),
    'vs.core/prog-h-mesh-yield': ('$vs_vf_yield_b', 1),
    # vs.thread's own hooks (vs/src/vs/thread.vs MESH HOOKS: compiled into every program that requires vs.thread)
    'vs.base.thread/mesh-active?': ('$vs_mesh_active', 0),
    'vs.base.thread/mesh-pool-size': ('$vs_vf_pool_size_b', 0),
    'vs.base.thread/mesh-spawn': ('$vs_vf_spawn_b', 1),
    'vs.base.thread/mesh-await': ('$vs_vf_await_b', 2),
    'vs.base.thread/mesh-result': ('$vs_vf_result', 1),
    'vs.base.thread/mesh-claim': ('$vs_vf_claim_b', 2),
    'vs.base.thread/mesh-rethrow': ('$vs_vf_rethrow', 1),
    'vs.base.thread/worker-id': ('$vs_vf_tid_b', 0),
    # THE LEAVES (B-11, 2026-10-27): each vs.thread hook above is one call to its `<hook>*` leaf, the literal placeholder,
    # defined after every public hook. THE INLINER copies a public hook's body — that call — into every later root
    # (lifted closures of later units included), where a rewire of the public NAME never reaches; the leaf is what
    # those copies call, so the leaf is what the rewire must reach. The public names stay rewired too (a direct call
    # of the named function takes one hop fewer).
    'vs.base.thread/mesh-active?*': ('$vs_mesh_active', 0),
    'vs.base.thread/mesh-pool-size*': ('$vs_vf_pool_size_b', 0),
    'vs.base.thread/mesh-spawn*': ('$vs_vf_spawn_b', 1),
    'vs.base.thread/mesh-await*': ('$vs_vf_await_b', 2),
    'vs.base.thread/mesh-result*': ('$vs_vf_result', 1),
    'vs.base.thread/mesh-claim*': ('$vs_vf_claim_b', 2),
    'vs.base.thread/mesh-rethrow*': ('$vs_vf_rethrow', 1),
    'vs.base.thread/worker-id*': ('$vs_vf_tid_b', 0),
}
# a public hook -> its leaf: a caller of the public hook is served when its body calls either (THE INLINER copies the
# public hook's one-call body into it, so a live caller normally calls the leaf)
LEAF_OF = {h: h + '*' for h in ('vs.base.thread/mesh-active?', 'vs.base.thread/mesh-pool-size', 'vs.base.thread/mesh-spawn',
                                 'vs.base.thread/mesh-await', 'vs.base.thread/mesh-result', 'vs.base.thread/mesh-claim',
                                 'vs.base.thread/mesh-rethrow', 'vs.base.thread/worker-id')}
# the auto-parallel engine's prims, rewired by shape below (not by the table): hooks all the same
PRIM_HOOKS = ['vs.core/prog-h-future-spawn', 'vs.core/prog-h-future-join', 'vs.core/prog-h-worker?']
# a caller each hook must be CALLED from when that caller is in the program (a live body): the evidence that the hook
# was not inlined. A live caller with no call of its hook is a corpus whose hook is defined before that caller.
HOOK_CALLERS = {
    'vs.core/prog-h-mesh-active?': ['vs.core/prog--thread-future', 'vs.core/prog--yield--1'],
    'vs.core/prog-h-mesh-spawn': ['vs.core/prog--thread-future'],
    'vs.core/prog-h-vfuture-slot-poll': ['vs.core/prog-h-vfuture-deref-slot', 'vs.core/prog-h-future-done?'],
    'vs.core/prog-h-vfuture-slot-await': ['vs.core/prog-h-vfuture-deref-slot'],
    'vs.core/prog-h-vfuture-slot-claim': ['vs.core/prog-h-vfuture-deref-slot'],
    'vs.core/prog-h-vfuture-slot-result': ['vs.core/prog-h-vfuture-deref-slot'],
    'vs.core/prog-h-vfuture-slot-resolve': ['vs.core/prog--vfuture-resolve--2'],
    'vs.core/prog-h-vfuture-slot-cancel': ['vs.core/prog-h-future-cancel'],
    'vs.core/prog-h-signal-new': ['vs.core/prog--vfuture--0'],
    'vs.core/prog-h-mesh-yield': ['vs.core/prog--yield--1'],
    # each caller below calls its hook in its OWN body (inlined_hooks() reads the caller's wasm body, and a (fn ...) inside the
    # caller is a lifted clo-* function, not that body): a hook called only from a lambda must not be named here (L06 round 3, B1)
    'vs.core/prog-h-future-spawn': ['vs.core/prog-h-par-dispatch', 'vs.core/prog-h-lzpmap-fill'],   # the =>> pipeline and pmap's window (L06 M1)
    # prog-h-future-join: NO caller named (c-speed U2.1 PD, 2026-11-07): prog-h-par-dispatch joins every future of a batch
    # before rethrowing the first exception, each join inside a try, and core.vs's try lowers its body into lifted clo-*
    # functions — the join is called only from those (MEASURED on pair 61a516ab: callers of the hook are clo-eb4996dc… and
    # clo-c8d0c4ec…), so by the rule above par-dispatch may not be named; the rewire by name still reaches the hook
    'vs.core/prog-h-future-join': [],
    'vs.core/prog-h-worker?': ['vs.core/prog--thread-pmap-chunks--2', 'vs.core/prog--thread-pmap--2'],
    # rewired by name (below) though not a PRIM_HOOK: the pool size the engine's slices, pmap's lookahead window and
    # thread-warm-pool! read -- listed so check-mesh-hooks and the harness par-hooks check see it inlined (L06, N4)
    'vs.core/prog--available-processors--0': ['vs.core/prog-h-par-slices', 'vs.core/prog--thread-pmap--2',
                                              'vs.core/prog--thread-warm-pool!--0', 'vs.core/prog--thread-warm-pool!--1'],
    'vs.base.thread/mesh-active?': ['vs.base.thread/thread-future'],
    'vs.base.thread/mesh-spawn': ['vs.base.thread/thread-future'],
    'vs.base.thread/mesh-await': ['vs.base.thread/join-slot'],
    'vs.base.thread/mesh-result': ['vs.base.thread/join-slot'],
    'vs.base.thread/mesh-claim': ['vs.base.thread/join-slot'],
    'vs.base.thread/mesh-rethrow': ['vs.base.thread/join-slot'],
    'vs.base.thread/mesh-pool-size': ['vs.base.thread/available-processors'],
    'vs.base.thread/worker-id': ['vs.base.thread/thread-worker?'],
    # THE LEAVES' one caller each is its public hook: a public hook whose body does not call its leaf is a FOLDED HOOK —
    # the leaf was a template when the hook was compiled (defined before it: the order check-mesh-hooks holds), and
    # every copy of the hook carries the placeholder's constant. Fatal here, never a silent 0 / false.
    'vs.base.thread/mesh-active?*': ['vs.base.thread/mesh-active?'],
    'vs.base.thread/mesh-pool-size*': ['vs.base.thread/mesh-pool-size'],
    'vs.base.thread/mesh-spawn*': ['vs.base.thread/mesh-spawn'],
    'vs.base.thread/mesh-await*': ['vs.base.thread/mesh-await'],
    'vs.base.thread/mesh-result*': ['vs.base.thread/mesh-result'],
    'vs.base.thread/mesh-claim*': ['vs.base.thread/mesh-claim'],
    'vs.base.thread/mesh-rethrow*': ['vs.base.thread/mesh-rethrow'],
    'vs.base.thread/worker-id*': ['vs.base.thread/worker-id'],
}


def inlined_hooks(wat, names_path, spans):
    """[(hook, caller)] for every caller live in this program (a real body) that does not call its hook: the hook was
    inlined into it (or is absent), so the rewire cannot reach that caller."""
    out = []
    for hook, callers in HOOK_CALLERS.items():
        h = find_func(names_path, hook)
        # a public hook with a leaf (LEAF_OF): THE INLINER copies the hook's one-call body into its callers, so a live
        # caller normally calls the LEAF; either call is the hook reached by a rewire
        leaf = find_func(names_path, LEAF_OF[hook]) if hook in LEAF_OF else None
        for c in callers:
            ci = find_func(names_path, c)
            if ci is None or is_stub(wat, ci, spans):
                continue
            body = func_body(wat, ci, spans) or ''
            called = [i for i in (h, leaf) if i is not None
                      and re.search(r'\b(call|return_call|ref\.func) %d\b' % i, body)]
            if not called:
                out.append((hook, c))
    return out


def snap_offset(n_image):
    """THE BOOT SNAPSHOT's globals area: after the image, 8-aligned, one 8-byte slot per mutable global."""
    return (IMAGE + 4 * n_image + 7) & ~7


def tcb_size(n_image, n_snap=0):
    return snap_offset(n_image) + 8 * n_snap if n_snap else IMAGE + 4 * n_image


def max_data_end(wasm_path):
    """True max end of ACTIVE data segments: the bytes instantiation writes (passive segments are ignored)."""
    try:
        p = subprocess.run(['wasm-objdump', '-x', wasm_path],
                           capture_output=True, text=True, check=True)
    except Exception as e:
        print(f'wasm-objdump failed ({e}); assuming no active data', file=sys.stderr)
        return 0
    best = 0
    for m in re.finditer(r'segment\[\d+\] memory=0 size=(\d+) - init i32=(\d+)', p.stdout):
        size, off = int(m.group(1)), int(m.group(2))
        if off + size > best:
            best = off + size
    return best


def place_tcb(wasm_path, n_image, n_snap=0):
    """Returns (tcb_base, bump_target, max_end, size).

    tcb_base is 16-aligned at max(HEADER_SIZE, max_end) + TCB_PAD, so no active data segment can reach it.
    bump_target is one past the highest 1MB region the TCB touches; vs_thread_init raises REGION_CTR to at least
    that, fencing the TCB off from the allocator."""
    e = max_data_end(wasm_path)
    size = tcb_size(n_image, n_snap)
    base = (max(e, HEADER_SIZE) + TCB_PAD + 15) & ~15
    idx_hi = max(0, (base + size - 1 - HEADER_SIZE) // REGION_SIZE)
    target = idx_hi + 1
    assert base >= e + TCB_PAD, 'TCB must clear max data end'
    assert base + size <= HEADER_SIZE + target * REGION_SIZE, 'TCB must fit fenced regions'
    return base, target, e, size


# ----------------------------------------------------------------------------------------------------------------
# reading the module's text
# ----------------------------------------------------------------------------------------------------------------
FUNC_RE = re.compile(r'^  \(func \(;(\d+);\)', re.M)
FIELD_RE = re.compile(r'^  \((?!func)', re.M)


def func_spans(wat):
    """{func index: (start, end)}: a func runs to the next func header, or to the first non-func module field."""
    heads = [(int(m.group(1)), m.start()) for m in FUNC_RE.finditer(wat)]
    spans = {}
    for k, (i, st) in enumerate(heads):
        if k + 1 < len(heads):
            en = heads[k + 1][1]
        else:
            m = FIELD_RE.search(wat, st + 1)
            en = m.start() if m else len(wat)
        spans[i] = (st, en)
    return spans


def func_body(wat, fidx, spans=None):
    spans = spans or func_spans(wat)
    if fidx not in spans:
        return None
    s, e = spans[fidx]
    return wat[s:e]


def code_lines(body):
    """the instruction lines of a func's text (header, locals and params dropped)"""
    out = []
    for l in body.strip().split('\n')[1:]:
        t = l.strip()
        if t and not t.startswith('(local') and not t.startswith('(param'):
            out.append(t)
    return out


def is_stub(wat, fidx, spans=None):
    """True when the function is a bare `unreachable`: a link stub (nothing calls the name, or the setter the link
    does not emit)."""
    b = func_body(wat, fidx, spans)
    if b is None:
        return True
    return code_lines(b) in (['unreachable)'], ['unreachable', ')'])


def _uleb(data, i):
    r = s = 0
    while True:
        b = data[i]
        i += 1
        r |= (b & 0x7F) << s
        s += 7
        if not b & 0x80:
            return r, i


def global_names_from_wasm(path):
    """{global index: name} from the module's name section (the global-names subsection, id 7) — the kernel's
    name channel (filewindow-2 B7: indices resolved from the kernel's name section or the link map; the .names
    sidecar carries function names only, by design, L05). {} when the module carries no name section."""
    try:
        with open(path, 'rb') as f:
            data = f.read()
    except OSError:
        return {}
    if data[:4] != b'\0asm':
        return {}
    i = 8
    while i < len(data):
        sid = data[i]
        i += 1
        size, i = _uleb(data, i)
        body, nxt = data[i:i + size], i + size
        if sid == 0:
            nlen, j = _uleb(body, 0)
            if body[j:j + nlen] == b'name':
                k = j + nlen
                while k < len(body):
                    sub = body[k]
                    k += 1
                    sz, k = _uleb(body, k)
                    if sub == 7:  # global names: a name map (index, name)*
                        out, cnt, p = {}, *_uleb(body, k)
                        for _ in range(cnt):
                            idx, p = _uleb(body, p)
                            ln, p = _uleb(body, p)
                            out[idx] = body[p:p + ln].decode('utf-8', 'replace')
                            p += ln
                        return out
                    k += sz
        i = nxt
    return {}


def global_names_from_wat(wat):
    """{global index: name} from names carried on the WAT's global declarations, in either order
    (`(global $name ...)` or `(global (;i;) $name ...)`); an unnamed declaration takes its ordinal index."""
    out = {}
    for ordinal, m in enumerate(re.finditer(
            r'^  \(global (?:\(;(\d+);\) )?(\$[^\s()]+)?', wat, re.M)):
        idx = int(m.group(1)) if m.group(1) is not None else ordinal
        if m.group(2):
            out[idx] = m.group(2)[1:]
    return out


def reloc_chunks(names_path):
    """THE RELOCATION CHUNKS' function indices: a program link writes `_start`'s leaf relocations into functions of 2,048,
    which only `_start` calls and the names file spells `_start.r<k>` (boot.vs $lk_rchunk)."""
    with open(names_path) as f:
        return {int(m.group(1)) for m in (re.match(r'(\d+)\t_start\.r\d+$', l) for l in f) if m}


def image_globals(wat, spans, names=None, chunks=()):
    """The relocated-leaf globals: mutable i32 globals whose every `global.set` is inside `_start`. Returns
    (sorted list of global indices, start func index, mixed, excluded). A mutable global `_start` sets AND another function sets
    is per-thread state seeded by init, not an image member (reported in `mixed`).

    B7 (filewindow-2, BLOCKING): a `ThreadUnsafe_` global is per-instance state by definition and must never be
    adopted from main's image — if a tier-2 inline ever puts its only set inside `_start`, index-only selection
    would adopt it and every worker would share main's copy. Names come from `names` (the caller resolves them
    from the module's name section) merged over any names the WAT itself carries; a `ThreadUnsafe_`-named global
    that would enter the image is EXCLUDED instead and reported in `excluded`.

    `chunks` (reloc_chunks): their sets are `_start`'s own. MEASURED before (2026-12-23, pair 149fe813939a249f,
    test/perf/scaling_fold.vs): 513 of the program's leaves were set by `_start.r0`, so the image left them out, a worker
    read 0 for each and the mesh trapped."""
    m = re.search(r'\(export "_start" \(func (\d+)\)\)', wat)
    if not m:
        print('FATAL: no _start export', file=sys.stderr)
        sys.exit(1)
    start = int(m.group(1))
    sets = {}
    for fi, (s, e) in spans.items():
        for g in re.findall(r'global\.set (\d+)', wat[s:e]):
            sets.setdefault(int(g), set()).add(start if fi in chunks else fi)
    types = {}
    for mm in re.finditer(r'^  \(global \(;(\d+);\) (?:\$[^\s()]+ )?(\(mut )?(\w+)\)?', wat, re.M):
        types[int(mm.group(1))] = (bool(mm.group(2)), mm.group(3))
    names = {**global_names_from_wat(wat), **(names or {})}
    img, mixed, excluded = [], [], []
    for g, fs in sets.items():
        if start not in fs:
            continue
        if fs != {start}:
            mixed.append(g)
            continue
        mut, ty = types.get(g, (False, '?'))
        if not mut or ty != 'i32':
            print(f'FATAL: _start sets global {g} of type {"mut " if mut else ""}{ty}: the globals image carries '
                  f'mutable i32 globals only; refusing a module whose workers would run with a wrong copy',
                  file=sys.stderr)
            sys.exit(2)
        if names.get(g, '').startswith('ThreadUnsafe_'):
            excluded.append(g)
            continue
        img.append(g)
    return sorted(img), start, sorted(mixed), sorted(excluded)


def orig_nparams(wat, fidx):
    """the number of i32 parameters func fidx declares in its header line (wasm2wat folds them into `(param ...)`)"""
    st = wat.find(f'(func (;{fidx};)')
    if st < 0:
        return None
    line = wat[st:wat.find('\n', st)]
    return sum(len(m.split()) for m in re.findall(r'\(param ([^)]*)\)', line))


_NAMES_INDEX = {}   # names_path -> {name: [indices, sorted]}: the names file read once a run (it does not change during one)
_TYPED = set()      # the module's typed instances (note_typed_instances): never a name's live definition


def note_typed_instances(wat):
    """THE TYPED INSTANCES are no definition: a def whose summary names typed signatures carries, beside its entry, one
    function per signature, `(the params at their valtypes) -> (i32 the tag, the result's valtype)`
    (src/vs/jit/runtime_abi.vs, THE INSTANCES), and the link names it with the def's own name. Every def entry and leg
    answers one value, so a function of two results is an instance. MEASURED before (2026-12-20, landing #21's pair
    3c962a81719309be, test/perf/scaling_fold.vs): the names file listed vs.core/prog-h-vfuture-slot-poll at 10612,
    `(result i32)`, and 10613, its `typed 0 any>long` instance `(result i32 i64)`; find_func took the highest, the
    instance, and inlined_hooks() read four hooks as inlined (FATAL, exit 3; gate 16 `SCALING: FAIL transform`). The
    module held 763 two-result functions, every one under a name listed more than once."""
    _NAMES_INDEX.clear()
    _TYPED.clear()
    _TYPED.update(int(m.group(1)) for m in
                  re.finditer(r'^  \(func \(;(\d+);\) \(type \d+\)(?: \(param[^)]*\))? \(result \S+ \S+\)', wat, re.M))


def find_all_funcs(names_path, target):
    """every index the names file gives `target`, ascending, its typed instances left out (note_typed_instances).
    MEASURED before (cProfile, a hello's module): the file re-read and re-split for each of 123 lookups, 1.0 s of the
    transform"""
    ix = _NAMES_INDEX.get(names_path)
    if ix is None:
        ix = {}
        with open(names_path) as f:
            for line in f:
                parts = line.strip().split('\t')
                if len(parts) >= 2 and int(parts[0]) not in _TYPED:
                    ix.setdefault(parts[1], []).append(int(parts[0]))
        for v in ix.values():
            v.sort()
        _NAMES_INDEX[names_path] = ix
    return list(ix.get(target, ()))


def find_func(names_path, target):
    """The LIVE definition of `target`: its index, or None. A name defined once is that one index. A name defined more
    than once is a MEMBER link's member-replaced row: the builder's superseded copy (a bare `unreachable` stub, the
    template's own index, lower) and the live member, which the link appends after the template's functions -- so the
    live one is the HIGHEST index (vs/src/vs/kernel/wasm/boot.vs $lk_repoint, "the maps span the template AND the linked
    functions": the template's functions are indices < nT and every linked def is nT or above; the re-point sends every
    template call of the name to the linked def, so the lower copy is unreachable). Taking the lowest index read the
    stub: inlined_hooks() skipped a member-replaced caller and read a new callee as absent (L06 round 3 report 3.2)."""
    idxs = find_all_funcs(names_path, target)
    return idxs[-1] if idxs else None


def func_end(wat_text, start):
    depth = 0
    i = start
    in_str = False
    while i < len(wat_text):
        c = wat_text[i]
        if c == '"' and wat_text[i - 1] != '\\':
            in_str = not in_str
        elif not in_str:
            if c == '(':
                depth += 1
            elif c == ')':
                depth -= 1
                if depth == 0:
                    break
        i += 1
    return i + 1


def replace_func(wat_text, fidx, new_func_wat):
    """Replace func fidx with new_func_wat (a complete func definition)."""
    start = wat_text.find(f'(func (;{fidx};)')
    if start < 0:
        return None
    return wat_text[:start] + new_func_wat + wat_text[func_end(wat_text, start):]


def rewire_future_arity(wat_text, fidx, invoke_idx, new_call):
    """Rewire one legacy thread-future arity leg: every leg ends with `call <invoke_idx>` on the 0-arity thunk
    (the 1-arity's `(f)`, the 2/3-arity legs' delegated thunks); that trailing invoke becomes `call <new_call>`.
    None when the leg does not end with the invoke (an elided `unreachable` leg, or a leg already delegating to the
    core row)."""
    start = wat_text.find(f'(func (;{fidx};)')
    if start < 0:
        return None
    end = func_end(wat_text, start)
    body = wat_text[start:end]
    calls = list(re.finditer(r'call (\d+)', body))
    if not calls or int(calls[-1].group(1)) != invoke_idx:
        return None
    last = calls[-1]
    new_body = body[:last.start()] + f'call {new_call}' + body[last.end():]
    return wat_text[:start] + new_body + wat_text[end:]


# ----------------------------------------------------------------------------------------------------------------
# the TCB's code
# ----------------------------------------------------------------------------------------------------------------
def prims(invoke_idx, tcb_base, bump_target, img, release_idx=None, ks_sync_idx=None, cancel_throw_idx=None,
          hold_mark_idx=None, hold_rel_idx=None, endhold_idx=None, take_idx=None, mesh_hold_idx=None,
          ls_idx=None, so_idx=None, sc_idx=None):
    A = lambda off: tcb_base + off
    nimg = len(img)
    publish = '\n'.join(f'  (i32.store (i32.const {A(IMAGE) + 4 * k}) (global.get {g}))' for k, g in enumerate(img))
    adopt = '\n'.join(f'  (global.set {g} (i32.load (i32.const {A(IMAGE) + 4 * k})))' for k, g in enumerate(img))
    release_call = f'(call {release_idx}) ' if release_idx is not None else ''
    ks_call = f'(drop (call {ks_sync_idx}))' if ks_sync_idx is not None else ''
    cancel_call = f'(drop (call {cancel_throw_idx}))' if cancel_throw_idx is not None else ''
    # L04 MF1 round 2b (M2) / round 4 (MF-2): a task is a UNIT on the worker that runs it, as task-run! and serve are on main — the
    # thread's hold list mark (rt-unit-begin: kernel eve_hold_mark) before the task's closure runs and rt-unit-end(mark) (kernel
    # eve_hold_release_to) after it settles, so a binding hold the task's unwinding skipped (a throw out of a let) and every closure
    # capture hold the task made are released when the task ends, not held for the pool's life. Emitted only when the link's names
    # carry both rows (the program rows `program/prog:vs.core/rt-unit-begin` / `rt-unit-end`, else the kernel spelling).
    hold_mark = f'(local.set $hmark (call {hold_mark_idx}))' if hold_mark_idx is not None and hold_rel_idx is not None else ''
    unit_end = f'(drop (call {hold_rel_idx} (local.get $hmark)))' if hold_mark_idx is not None and hold_rel_idx is not None else ''
    # U0 (perf-1brc-vanilla, 2026-10-25): the task's RESULT crosses the unit's end. The unit's toss frees every block the
    # task allocated that no holder took — the result, stored raw into the mailbox, among them (MEASURED: a pmap of
    # several chunks answered another task's garbage, run to run). The mailbox is a counted keeper: the result is held
    # before the toss (rt-unit-end-hold; where that row is not linked, rt-mesh-hold — the same tally_hold — then the plain
    # unit end), and the joiner that wins the slot's claim lets that hold go with rt-take once its own scope keeps the
    # value ($vs_thread_join, $vs_vfuture_claim_ok, $vs_vf_claim1_b). EVERY value a slot's result word carries is held
    # the same way — a task's result or thrown payload ($vs_run_task), a yielded value ($vs_mesh_yield), a resolved one
    # ($vs_vfuture_resolve) — so a take always lets go of the slot's own hold, never another holder's. With no hold row
    # nothing is held and nothing is taken. With a hold row but no rt-take the slot's hold is never let go: a leak, never
    # a use-after-free.
    # G1 Y2b (2026-10-31): BEFORE, the result was held only when BOTH rt-unit-end-hold and rt-take linked, and in a
    # vs.thread program neither did (no corpus code it reaches called them; thread.vs now roots them in mesh-spawn*), so
    # every result was tossed under its joiner (MEASURED: main's println of a joined [0 7] faulted at 0x73763a01, the
    # bytes ":vs" of a string that reused the block — g1_y2a_cce_min.vs on pair c3b47e11).
    slot_held = mesh_hold_idx is not None
    if not slot_held:
        res_end = unit_end
    elif endhold_idx is not None and unit_end:
        res_end = f'(drop (call {endhold_idx} (local.get $hmark) (local.get $res)))'
    else:
        res_end = f'(drop (call {mesh_hold_idx} (local.get $res))) {unit_end}'
    take_ok = take_idx is not None and slot_held

    def take_settled(st_expr, val_expr):
        """the joiner's take of a claimed slot's result word: only a done (3) or thrown (4) slot carries a held value"""
        if not take_ok:
            return ''
        return (f'(if (i32.le_u (i32.sub {st_expr} (i32.const 3)) (i32.const 1)) '
                f'(then (drop (call {take_idx} {val_expr}))))')
    take_join = take_settled('(local.get $st)', '(local.get $res)')
    take_claim = take_settled('(local.get $expect)', '(local.get $res)')
    yield_hold = f'(drop (call {mesh_hold_idx} (local.get $v)))' if slot_held else ''
    resolve_hold = f'(drop (call {mesh_hold_idx} (local.get $value)))' if slot_held else ''
    # THE COMPOSITION (the ruling, Oct 25 23:24 — the wins of both): U0/U5 above stays THE transfer mechanism —
    # the result is held at the unit's end (rt-unit-end-hold) and taken by the receiver (rt-take). L24's K4
    # leg-scope discipline wraps the leg INSIDE the unit: the leg opens its own scope (leg:r.so) after the
    # unit's mark and the result is held out by rt-unit-end-hold BEFORE the leg scope's close (leg:r.sc) —
    # in $vs_run_task the order is res_end (the held unit end) then task_close;
    # the unit's own end tosses its scope and every scope above it, so when the unit rows are present the
    # close pops nothing (tally_scope_toss: a depth not open pops nothing — a second toss is a no-op), and
    # when they are absent the close is the leg's only toss. Either way the leg's temporaries die with the
    # leg instead of reaching the worker run's keep (L24 r5a, MEASURED 2026-10-24: pages 1,073 -> 29,985
    # over a 1M-element auto-par reduce on 4 workers with no scope open).
    task_open = f'(local.set $tscope (call {so_idx}))' if so_idx is not None and sc_idx is not None else ''
    task_close = f'(drop (call {sc_idx} (i32.const 0) (local.get $tscope)))' if so_idx is not None and sc_idx is not None else ''
    # The closure side (L24 K4's input, on U5's rows): the closure is HELD when it is posted — a spawn inside
    # a loop iteration whose scope tosses before the worker runs it left a join reading a freed closure
    # (MEASURED 2026-10-24, ClassCastException #object[]). The post's hold is the ONE point U5 has no row
    # for: rt-unit-end-hold ends a unit as it holds (program_runtime.vs pm_unit_end_hold = tally_hold +
    # pm_unit_end) and at a post there is no unit of the poster's to end — so the post holds through
    # rt-mesh-hold, program-runtime's standalone tally_hold row, and nothing else of K4's transfer lands.
    # The post's hold is kept until the worker has RUN the closure: then, still inside the task's unit, the
    # worker TAKES it (rt-take: tally_release — the post's hold goes, the open scope, the leg's, keeps it) and
    # the unit's toss frees it; with no rt-take, leg:r.ls drops the post's hold there; with neither, the hold
    # is never let go (a leak, never a use-after-free).
    # G1 Y2b (2026-10-31), the producer of the mesh ClassCastException #object[]: the hold was emitted only
    # when rt-take or leg:r.ls linked, and in a vs.thread program BOTH were link stubs (`unreachable`), so a
    # closure posted from inside a fn (`(mapv (fn [i] (thread-future (fn [] …))) …)`) was held by nothing:
    # its poster's scope freed it at its toss, main's next allocations reused the block, and the worker
    # invoked the reused block (leg!not-callable; MEASURED on pair c3b47e11: the worker's task threw before
    # it ran, 11 of 20 runs saw a block that is no fn kind at the invoke, 7/20 wasmtime and 3/20 node runs of
    # g1_y2a_cce_min.vs tripped). Why the take is AFTER the run and not before it: tally_release honors a
    # block an open log still notes by only dropping the holder's count, and the log that notes a posted
    # closure is the POSTER's — another thread's, whose scope may close while this worker still runs the
    # closure. After the run nothing on this thread reads it, so either custody is safe.
    clo_hold = f'(drop (call {mesh_hold_idx} (local.get $closure)))' if slot_held else ''
    if not slot_held:
        clo_release = ''
    elif take_idx is not None:
        clo_release = f'(drop (call {take_idx} (local.get $clo)))'
    elif ls_idx is not None:
        clo_release = f'(drop (call {ls_idx} (i32.const 0) (local.get $clo)))'
    else:
        clo_release = ''
    return f"""
(global $vs_tid (mut i32) (i32.const 0))
(global $vs_adopted (mut i32) (i32.const 0))
(global $vs_cur_task (mut i32) (i32.const 0))
(global $vs_has_task (mut i32) (i32.const 0))
(func $vs_mesh_set_worker_id (export "vs_mesh_set_worker_id") (param $id i32)
  ;; this instance's thread id: 0 = main, >= 1 = worker (mailbox index id - 1). Stamped by the host before any task.
  (global.set $vs_tid (local.get $id)))
(func $vs_thread_init (export "vs_thread_init") (param $nworkers i32) (result i32)
  (local $ctr i32) (local $old i32)
  ;; fence the TCB's regions off from the allocator (REGION_CTR, header cell 0), then publish the worker count.
  ;; Fresh shared memory is zero: no TCB word is cleared.
  (block $done
    (loop $bump
      (local.set $ctr (i32.atomic.load (i32.const 0)))
      (br_if $done (i32.ge_u (local.get $ctr) (i32.const {bump_target})))
      (local.set $old
        (i32.atomic.rmw.cmpxchg (i32.const 0)
          (local.get $ctr) (i32.const {bump_target})))
      (br_if $done (i32.eq (local.get $old) (local.get $ctr)))
      (br $bump)))
  (i32.atomic.store (i32.const {A(T_NW)}) (local.get $nworkers))
  (i32.atomic.store (i32.const {A(T_IMGN)}) (i32.const {nimg}))
  (i32.const 0))
(func $vs_mesh_shutdown (export "vs_mesh_shutdown")
  ;; the host's exit: set the flag, then wake every worker parked on its queue so none waits out the 100 ms bound.
  (local $i i32) (local $nw i32)
  (i32.atomic.store (i32.const {A(T_SHUT)}) (i32.const 1))
  (local.set $nw (i32.atomic.load (i32.const {A(T_NW)})))
  (loop $w
    (if (i32.lt_u (local.get $i) (local.get $nw))
      (then
        (drop (memory.atomic.notify (call $q_entry (local.get $i)
                                       (i32.atomic.load offset=4
                                         (i32.add (i32.const {A(CTRL)}) (i32.shl (local.get $i) (i32.const 4)))))
                                    (i32.const -1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $w)))))
(func $q_entry (param $w i32) (param $pos i32) (result i32)
  (i32.add (i32.const {A(QUEUES)})
    (i32.add (i32.mul (local.get $w) (i32.const {QCAP * QENT}))
             (i32.shl (i32.and (local.get $pos) (i32.const {QCAP - 1})) (i32.const 3)))))
(func $slot_mbox (param $h i32) (result i32)
  (i32.add (i32.const {A(SLOTS)}) (i32.shl (i32.and (local.get $h) (i32.const 65535)) (i32.const 4))))
(func $handle_gen3 (param $h i32) (result i32)
  ;; the state word of this handle's allocation with state 0: generation << 3
  (i32.shl (i32.shr_u (local.get $h) (i32.const 16)) (i32.const 3)))
(func $settled (param $st i32) (result i32)
  (i32.le_u (i32.sub (local.get $st) (i32.const 3)) (i32.const 2)))
(func $vs_globals_publish
{publish}
  (nop))
(func $vs_globals_adopt (result i32)
  ;; 0 adopted, 1 the image this module was transformed with is not the one main published
  (if (i32.ne (i32.atomic.load (i32.const {A(T_IMGN)})) (i32.const {nimg}))
    (then (return (i32.const 1))))
{adopt}
  {ks_call}
  (global.set $vs_adopted (i32.const 1))
  (i32.const 0))
(func $vs_globals_ensure_published
  ;; main publishes once, at its first spawn: every leaf global is set before the first top-level form runs
  (if (i32.eq (i32.atomic.load (i32.const {A(T_IMG)})) (i32.const 2)) (then (return)))
  (if (i32.eqz (i32.atomic.rmw.cmpxchg (i32.const {A(T_IMG)}) (i32.const 0) (i32.const 1)))
    (then
      (call $vs_globals_publish)
      (i32.atomic.store (i32.const {A(T_IMG)}) (i32.const 2))
      (drop (memory.atomic.notify (i32.const {A(T_IMG)}) (i32.const -1))))
    (else
      (loop $w
        (if (i32.ne (i32.atomic.load (i32.const {A(T_IMG)})) (i32.const 2))
          (then
            (drop (memory.atomic.wait32 (i32.const {A(T_IMG)}) (i32.const 1) (i64.const 100000000)))
            (br $w)))))))
(func $slot_alloc (param $st i32) (result i32)
  ;; a free slot, taken by compare-and-swap (state 0 -> $st, generation + 1): the handle; -1 when no slot came free in
  ;; three full laps of the table with a 100 ms park after each (every one of the {NSLOTS} slots holds a task or a
  ;; settled future nobody has joined): the caller throws, naming it, instead of parking forever (L05 audit)
  (local $idx i32) (local $mbox i32) (local $w i32) (local $gen i32) (local $tries i32) (local $laps i32)
  (loop $scan
    (local.set $idx (i32.and (i32.atomic.rmw.add (i32.const {A(T_CUR)}) (i32.const 1)) (i32.const 65535)))
    (local.set $mbox (call $slot_mbox (local.get $idx)))
    (local.set $w (i32.atomic.load (local.get $mbox)))
    (if (i32.eqz (i32.and (local.get $w) (i32.const 7)))
      (then
        (local.set $gen (i32.and (i32.add (i32.shr_u (local.get $w) (i32.const 3)) (i32.const 1)) (i32.const 32767)))
        (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $w)
                      (i32.or (i32.shl (local.get $gen) (i32.const 3)) (local.get $st)))
                    (local.get $w))
          (then (return (i32.or (i32.shl (local.get $gen) (i32.const 16)) (local.get $idx)))))))
    ;; occupied (a future nobody has claimed) or the race was lost: the next slot; after a full lap, park briefly
    (local.set $tries (i32.add (local.get $tries) (i32.const 1)))
    (if (i32.ge_u (local.get $tries) (i32.const {NSLOTS}))
      (then
        (local.set $tries (i32.const 0))
        (local.set $laps (i32.add (local.get $laps) (i32.const 1)))
        (if (i32.ge_u (local.get $laps) (i32.const 3)) (then (return (i32.const -1))))
        (drop (memory.atomic.wait32 (local.get $mbox) (local.get $w) (i64.const 100000000)))))
    (br $scan))
  (unreachable))
(func $enqueue (param $wid i32) (param $h i32)
  ;; post handle $h to worker $wid's ring: a position, room, the handle, then the sequence word that publishes it
  (local $t i32) (local $ctrl i32) (local $e i32) (local $hd i32)
  (local.set $ctrl (i32.add (i32.const {A(CTRL)}) (i32.shl (local.get $wid) (i32.const 4))))
  (drop (i32.atomic.rmw.add offset=8 (local.get $ctrl) (i32.const 1)))
  (local.set $t (i32.atomic.rmw.add (local.get $ctrl) (i32.const 1)))
  (block $room
    (loop $full
      (local.set $hd (i32.atomic.load offset=4 (local.get $ctrl)))
      (br_if $room (i32.lt_u (i32.sub (local.get $t) (local.get $hd)) (i32.const {QCAP})))
      (drop (memory.atomic.wait32 (i32.add (local.get $ctrl) (i32.const 4)) (local.get $hd) (i64.const 100000000)))
      (br $full)))
  (local.set $e (call $q_entry (local.get $wid) (local.get $t)))
  (i32.store offset=4 (local.get $e) (local.get $h))
  (i32.atomic.store (local.get $e) (i32.add (local.get $t) (i32.const 1)))
  (drop (memory.atomic.notify (local.get $e) (i32.const -1))))
(func $vs_thread_spawn_to (param $closure i32) (param $wid i32) (result i32)
  ;; post a task: to worker $wid (a named worker), or round-robin when $wid < 0
  (local $nw i32) (local $h i32) (local $mbox i32) (local $named i32)
  (call $vs_globals_ensure_published)
  (local.set $named (i32.ge_s (local.get $wid) (i32.const 0)))
  (local.set $nw (i32.atomic.load (i32.const {A(T_NW)})))
  (if (i32.lt_s (local.get $wid) (i32.const 0))
    (then (local.set $wid (call $least_loaded (local.get $nw))))
    (else (local.set $wid (i32.rem_u (local.get $wid) (local.get $nw)))))
  (local.set $h (call $slot_alloc (i32.const 7)))
  (if (i32.lt_s (local.get $h) (i32.const 0)) (then (return (i32.const -1))))
  (local.set $mbox (call $slot_mbox (local.get $h)))
  {clo_hold}
  (i32.store offset=4 (local.get $mbox) (local.get $closure))
  ;; +12: 1 when the task is posted to a NAMED worker (only that worker runs it; a joining worker never helps with it)
  (i32.store offset=12 (local.get $mbox) (local.get $named))
  ;; the state store is the release every reader of the closure synchronizes with
  (i32.atomic.store (local.get $mbox) (i32.or (call $handle_gen3 (local.get $h)) (i32.const 1)))
  (call $enqueue (local.get $wid) (local.get $h))
  (local.get $h))
(func $least_loaded (param $nw i32) (result i32)
  ;; the worker with the fewest tasks posted to it and not yet finished (ctrl +8), scanning from a round-robin start
  ;; so equal loads spread: a task never queues behind a busy worker while another is idle (M7's imbalance)
  (local $start i32) (local $best i32) (local $bl i32) (local $k i32) (local $w i32) (local $l i32)
  (local.set $start (i32.rem_u (i32.atomic.rmw.add (i32.const {A(T_RR)}) (i32.const 1)) (local.get $nw)))
  (local.set $best (local.get $start))
  (local.set $bl (call $load_of (local.get $start)))
  (local.set $k (i32.const 1))
  (block $done
    (loop $scan
      (br_if $done (i32.ge_u (local.get $k) (local.get $nw)))
      (br_if $done (i32.eqz (local.get $bl)))
      (local.set $w (i32.rem_u (i32.add (local.get $start) (local.get $k)) (local.get $nw)))
      (local.set $l (call $load_of (local.get $w)))
      (if (i32.lt_u (local.get $l) (local.get $bl))
        (then (local.set $best (local.get $w)) (local.set $bl (local.get $l))))
      (local.set $k (i32.add (local.get $k) (i32.const 1)))
      (br $scan)))
  (local.get $best))
(func $load_of (param $w i32) (result i32)
  (i32.atomic.load offset=8 (i32.add (i32.const {A(CTRL)}) (i32.shl (local.get $w) (i32.const 4)))))
(func $vs_thread_spawn (param $closure i32) (result i32)
  (call $vs_thread_spawn_to (local.get $closure) (i32.const -1)))
(func $vs_thread_join (param $h i32) (result i32)
  ;; wait for the task to settle, claim the slot, answer the value; a thrown task rethrows its payload (state 4),
  ;; a cancelled one answers cancellation (state 5). A stale handle answers 0.
  (local $mbox i32) (local $w i32) (local $st i32) (local $res i32) (local $g3 i32)
  ;; a negative handle is a spawn that found no slot (the auto-parallel prim joins without checking): trap, loudly
  (if (i32.lt_s (local.get $h) (i32.const 0)) (then (unreachable)))
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (loop $wait
    (local.set $w (i32.atomic.load (local.get $mbox)))
    (if (i32.ne (i32.and (local.get $w) (i32.const -8)) (local.get $g3)) (then (return (i32.const 0))))
    (local.set $st (i32.and (local.get $w) (i32.const 7)))
    (if (i32.eqz (local.get $st)) (then (return (i32.const 0))))
    (if (i32.eqz (call $settled (local.get $st)))
      (then
        (if (call $vs_help (local.get $h) (local.get $w)) (then (br $wait)))
        (drop (memory.atomic.wait32 (local.get $mbox) (local.get $w) (i64.const -1)))
        (br $wait))))
  (local.set $res (i32.load offset=8 (local.get $mbox)))
  ;; the take is the claim WINNER's, once, of a done or thrown slot's held value (a cancelled slot's word is no value)
  (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $w) (local.get $g3)) (local.get $w))
    (then (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
          {take_join}))
  (if (i32.eq (local.get $st) (i32.const 4)) (then (throw 0 (local.get $res))))
  (if (i32.eq (local.get $st) (i32.const 5)) (then {cancel_call} (return (i32.const 0))))
  (local.get $res))
(func $vs_vfuture_poll (param $h i32) (result i32)
  ;; the state of the handle's allocation; 0 for a freed or stale handle (the caller re-checks its own cell)
  (local $w i32)
  (local.set $w (i32.atomic.load (call $slot_mbox (local.get $h))))
  (if (i32.ne (i32.and (local.get $w) (i32.const -8)) (call $handle_gen3 (local.get $h))) (then (return (i32.const 0))))
  (local.set $w (i32.and (local.get $w) (i32.const 7)))
  (select (i32.const 1) (local.get $w) (i32.eq (local.get $w) (i32.const 7))))
(func $vs_vfuture_await (param $h i32) (param $ms i32) (result i32)
  ;; wait until the allocation settles (3/4/5) or is freed (0); $ms < 0 waits forever. A bounded wait is cut short
  ;; by a transition, so it re-waits a few times, then reports the state as it is.
  (local $mbox i32) (local $w i32) (local $st i32) (local $g3 i32) (local $n i32) (local $r i32)
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (loop $again
    (local.set $w (i32.atomic.load (local.get $mbox)))
    (if (i32.ne (i32.and (local.get $w) (i32.const -8)) (local.get $g3)) (then (return (i32.const 0))))
    (local.set $st (i32.and (local.get $w) (i32.const 7)))
    (if (i32.or (i32.eqz (local.get $st)) (call $settled (local.get $st))) (then (return (local.get $st))))
    (if (i32.ge_s (local.get $ms) (i32.const 0))
      (then
        (local.set $r (memory.atomic.wait32 (local.get $mbox) (local.get $w)
                        (i64.mul (i64.extend_i32_s (local.get $ms)) (i64.const 1000000))))
        (local.set $n (i32.add (local.get $n) (i32.const 1)))
        (if (i32.and (i32.ne (local.get $r) (i32.const 2)) (i32.lt_u (local.get $n) (i32.const 4)))
          (then (br $again)))
        (return (call $vs_vfuture_poll (local.get $h)))))
    (if (call $vs_help (local.get $h) (local.get $w)) (then (br $again)))
    (drop (memory.atomic.wait32 (local.get $mbox) (local.get $w) (i64.const -1)))
    (br $again))
  (unreachable))
(func $vs_help (param $h i32) (param $w i32) (result i32)
  ;; A WORKER that waits for a task still PENDING (1) in a queue runs it itself, now, on its own thread: the nested
  ;; @(future @(future x)) at one worker, or two workers each waiting on a task queued behind the other, would
  ;; otherwise wait forever. Main never helps (a future's body runs on a worker, VSv1's pool), nor does anyone help
  ;; with a task posted to a NAMED worker (slot +12): `in` a worker handle runs on that worker. Answers 1 when it ran
  ;; (or lost the race to run) the task, 0 when the caller must wait.
  (if (i32.eqz (global.get $vs_tid)) (then (return (i32.const 0))))
  (if (i32.ne (i32.and (local.get $w) (i32.const 7)) (i32.const 1)) (then (return (i32.const 0))))
  (if (i32.load offset=12 (call $slot_mbox (local.get $h))) (then (return (i32.const 0))))
  (call $vs_run_task (local.get $h))
  (i32.const 1))
(func $vs_vfuture_claim_ok (param $h i32) (param $expect i32) (result i32)
  ;; release a settled slot: 1 when this caller released it in the state it polled ($expect, 3/4/5), 0 when that is not a
  ;; settled state, the handle is stale, or another claimer won -- ONE compare-and-swap of (generation, state), so a
  ;; claim cannot take another allocation's slot. The caller reads the result word BEFORE it claims (the release wakes
  ;; a spawner parked on this slot). The answer is a flag, never the result word (L13 C17). A won claim of a done (3)
  ;; or thrown (4) slot TAKES the value the slot held (rt-take: the slot's hold goes, this thread's open scope keeps
  ;; it) -- the word read before the release, which is the word the caller read (the corpus joins, thread.vs join-slot
  ;; and core.vs prog-h-vfuture-deref-slot, read the result word, then claim, then store it in the future's cell).
  (local $mbox i32) (local $full i32) (local $res i32)
  (if (i32.gt_u (i32.sub (local.get $expect) (i32.const 3)) (i32.const 2)) (then (return (i32.const 0))))
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $full (i32.or (call $handle_gen3 (local.get $h)) (local.get $expect)))
  (local.set $res (i32.load offset=8 (local.get $mbox)))
  (if (i32.ne (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $full) (call $handle_gen3 (local.get $h)))
              (local.get $full))
    (then (return (i32.const 0))))
  (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
  {take_claim}
  (i32.const 1))
(func $vs_signal_new (result i32)
  ;; a signal slot (state 6): an allocation with no task, no queue entry
  (call $slot_alloc (i32.const 6)))
(func $vs_vfuture_resolve (param $h i32) (param $value i32) (result i32)
  ;; settle a task-pending (1) or signal-pending (6) slot as done (3): 1 won, 0 lost. The slot is reserved (7) while
  ;; the result is written, so a poller that sees 3 reads a finished result.
  (local $mbox i32) (local $w i32) (local $st i32) (local $g3 i32)
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (local.set $w (i32.atomic.load (local.get $mbox)))
  (local.set $st (i32.and (local.get $w) (i32.const 7)))
  (if (i32.and (i32.eq (i32.and (local.get $w) (i32.const -8)) (local.get $g3))
               (i32.or (i32.eq (local.get $st) (i32.const 1)) (i32.eq (local.get $st) (i32.const 6))))
    (then
      (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $w) (i32.or (local.get $g3) (i32.const 7)))
                  (local.get $w))
        (then
          ;; the slot holds what it carries (its claimer takes it)
          {resolve_hold}
          (i32.store offset=8 (local.get $mbox) (local.get $value))
          (i32.atomic.store (local.get $mbox) (i32.or (local.get $g3) (i32.const 3)))
          (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
          (return (i32.const 1))))))
  (i32.const 0))
(func $vs_vfuture_cancel (param $h i32) (result i32)
  ;; cancel a task-pending (1), signal-pending (6) or RUNNING (2) allocation (5): 1 won, 0 lost. A pending task is
  ;; freed by the worker that pops its handle, a running one by the worker that finishes it (its result is dropped),
  ;; a signal by a claimer.
  (local $mbox i32) (local $w i32) (local $st i32) (local $g3 i32)
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (local.set $w (i32.atomic.load (local.get $mbox)))
  (local.set $st (i32.and (local.get $w) (i32.const 7)))
  (if (i32.and (i32.eq (i32.and (local.get $w) (i32.const -8)) (local.get $g3))
               (i32.or (i32.or (i32.eq (local.get $st) (i32.const 1)) (i32.eq (local.get $st) (i32.const 6)))
                       (i32.eq (local.get $st) (i32.const 2))))
    (then
      (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $w) (i32.or (local.get $g3) (i32.const 5)))
                  (local.get $w))
        (then
          (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
          (return (i32.const 1))))))
  (i32.const 0))
(func $vs_mesh_active (result i32)
  ;; the mesh leg is always active in a thread-transformed module
  (i32.const 1))
(func $vs_thread_init_active (result i32)
  ;; there is no worker init to replay: the flag is always nil
  (i32.const 0))
(func $vs_invoke_guarded (param $clo i32) (result i32 i32)
  ;; Invoke the closure; answer (payload status): status 3 done, 4 thrown (payload = the tag's i32,
  ;; the thrown value's reference). A throwing body settles the slot -- it never kills the worker.
  (block $done (result i32 i32)
    (block $catch (result i32)
      (try_table
        (catch 0 $catch)
        (local.get $clo)
        (call {invoke_idx})
        (i32.const 3)
        (br $done))
      (unreachable))
    (i32.const 4)))
(func $vs_run_task (param $h i32)
  ;; one queued handle's turn on this thread: claim it (1 -> 2), run it with this instance's current-task scope set to
  ;; it (the mesh `yield`, $vs_mesh_yield, settles THAT task), then settle it -- through the reserved state 7, so the
  ;; result word is written only by the settler that won: a task that yielded (already 3) keeps its yielded value, a
  ;; task cancelled while it ran (5) keeps its cancellation and this worker frees it (its result is dropped).
  (local $mbox i32) (local $g3 i32) (local $pending i32) (local $w i32) (local $res i32) (local $st i32)
  (local $saved i32) (local $saved_has i32) (local $hmark i32) (local $tscope i32) (local $clo i32)
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (local.set $pending (i32.or (local.get $g3) (i32.const 1)))
  (if (i32.eq (i32.atomic.load (local.get $mbox)) (local.get $pending))
    (then
      (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $pending) (i32.or (local.get $g3) (i32.const 2)))
                  (local.get $pending))
        (then
          (local.set $saved (global.get $vs_cur_task))
          (local.set $saved_has (global.get $vs_has_task))
          (global.set $vs_cur_task (local.get $h))
          (global.set $vs_has_task (i32.const 1))
          {hold_mark}
          {task_open}
          (local.set $clo (i32.load offset=4 (local.get $mbox)))
          (call $vs_invoke_guarded (local.get $clo))
          (local.set $st)
          (local.set $res)
          ;; the closure has run: the post's hold goes, inside the unit (its scope keeps it, its toss frees it)
          {clo_release}
          (global.set $vs_cur_task (local.get $saved))
          (global.set $vs_has_task (local.get $saved_has))
          ;; reserve the settle (2 -> 7) BEFORE the unit ends, so the result is held exactly when it is stored: a task
          ;; that yielded (3: the yield's value, held, stands) or was cancelled while it ran (5) stores nothing and holds
          ;; nothing. A canceller finds 7 and loses (cancel takes 1, 6 or 2): the task has finished.
          (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (i32.or (local.get $g3) (i32.const 2))
                                              (i32.or (local.get $g3) (i32.const 7)))
                      (i32.or (local.get $g3) (i32.const 2)))
            (then
              {res_end}
              {task_close}
              (i32.store offset=8 (local.get $mbox) (local.get $res))
              (i32.atomic.store (local.get $mbox) (i32.or (local.get $g3) (local.get $st))))
            (else
              {unit_end}
              {task_close}
              ;; yielded (3: the yield's value stands) or cancelled while it ran (5: free it; a claimer may have won)
              (drop (i32.atomic.rmw.cmpxchg (local.get $mbox) (i32.or (local.get $g3) (i32.const 5)) (local.get $g3)))))
          (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
          (return)))))
  ;; not runnable: cancelled before it was picked up -> free it; resolved early, run by a helper, or already freed ->
  ;; nothing to do
  (local.set $w (i32.atomic.load (local.get $mbox)))
  (if (i32.eq (local.get $w) (i32.or (local.get $g3) (i32.const 5)))
    (then
      (if (i32.eq (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $w) (local.get $g3)) (local.get $w))
        (then (drop (memory.atomic.notify (local.get $mbox) (i32.const -1))))))))
(func $vs_mesh_yield (param $v i32) (result i32)
  ;; (yield v) inside a task this thread runs: the first yield settles the task (2 -> 7 -> 3) with v, so its joiner
  ;; wakes now; a later yield, or the body's own value, settles nothing (VSv1 thread.js:1913-1930). Answers 1 when it
  ;; settled, 0 outside any task (main: `yield` answers its argument) or after the first yield.
  (local $h i32) (local $mbox i32) (local $g3 i32)
  (if (i32.eqz (global.get $vs_has_task)) (then (return (i32.const 0))))
  (local.set $h (global.get $vs_cur_task))
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (if (i32.ne (i32.atomic.rmw.cmpxchg (local.get $mbox) (i32.or (local.get $g3) (i32.const 2))
                                      (i32.or (local.get $g3) (i32.const 7)))
              (i32.or (local.get $g3) (i32.const 2)))
    (then (return (i32.const 0))))
  ;; the slot holds what it carries: v is the task's, and the task's unit toss would free it under the joiner
  {yield_hold}
  (i32.store offset=8 (local.get $mbox) (local.get $v))
  (i32.atomic.store (local.get $mbox) (i32.or (local.get $g3) (i32.const 3)))
  (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
  (i32.const 1))
(func $vs_worker_loop (export "vs_worker_loop") (param $tcb i32) (param $wid i32) (result i32)
  ;; Block on this worker's ring: the next entry's sequence word is the only thing waited on, so a posted task
  ;; starts within one wake. Answers 0 on shutdown, 1 when the globals image does not match (a named host error).
  (local $ctrl i32) (local $h i32) (local $e i32) (local $s i32) (local $hnd i32)
  (local.set $ctrl (i32.add (i32.const {A(CTRL)}) (i32.shl (local.get $wid) (i32.const 4))))
  (loop $main
    (if (i32.atomic.load (i32.const {A(T_SHUT)}))
      (then {release_call}(return (i32.const 0))))
    (local.set $e (call $q_entry (local.get $wid) (local.get $h)))
    (local.set $s (i32.atomic.load (local.get $e)))
    (if (i32.eq (local.get $s) (i32.add (local.get $h) (i32.const 1)))
      (then
        (local.set $hnd (i32.load offset=4 (local.get $e)))
        (local.set $h (i32.add (local.get $h) (i32.const 1)))
        (i32.atomic.store offset=4 (local.get $ctrl) (local.get $h))
        (drop (memory.atomic.notify (i32.add (local.get $ctrl) (i32.const 4)) (i32.const -1)))
        (if (i32.eqz (global.get $vs_adopted))
          (then
            ;; main published before it posted this handle (publish, then enqueue): adopt once
            (if (i32.ne (i32.atomic.load (i32.const {A(T_IMG)})) (i32.const 2)) (then (return (i32.const 1))))
            (if (call $vs_globals_adopt) (then (return (i32.const 1))))))
        (call $vs_run_task (local.get $hnd))
        (drop (i32.atomic.rmw.sub offset=8 (local.get $ctrl) (i32.const 1))))
      (else
        (drop (memory.atomic.wait32 (local.get $e) (local.get $s) (i64.const 100000000)))))
    (br $main))
  (i32.const 0))
"""


# ----------------------------------------------------------------------------------------------------------------
# boxing: no raw slot, state or flag reaches a `.vs` value position (L13 C17)
# ----------------------------------------------------------------------------------------------------------------
def box_i32_idx(wat, names_path, spans):
    idx = find_func(names_path, 'program/leg:runtime.box-i32')
    if idx is None:
        print('FATAL: program/leg:runtime.box-i32 not in names: the mesh helpers cannot box their answers',
              file=sys.stderr)
        sys.exit(1)
    if is_stub(wat, idx, spans):
        print(f'FATAL: program/leg:runtime.box-i32 (func {idx}) is not a real function in this program',
              file=sys.stderr)
        sys.exit(1)
    return idx


def vfuture_box_prims(box_idx, nw_addr, take_res=''):
    # L24 K4: the one-argument claim takes the result it wins, of a done or thrown slot only (the slot's hold; '' when the
    # rows are absent — G1 Y2b: the same pairing as prims' take_ok)
    return f"""
(func $vs_unbox_int (param $r i32) (result i32)
  ;; the kernel's runtime_unbox_i32: the payload at +16 (an INT32 block; a LONG block's low word is the same read)
  (i32.load offset=16 (local.get $r)))
(func $vs_vf_spawn_b (param $clo i32) (result i32)
  (call {box_idx} (call $vs_thread_spawn (local.get $clo))))
(func $vs_vf_spawn_to_b (param $clo i32) (param $wid i32) (result i32)
  (call {box_idx} (call $vs_thread_spawn_to (local.get $clo) (call $vs_unbox_int (local.get $wid)))))
(func $vs_vf_join_b (param $g i32) (result i32)
  (call $vs_thread_join (call $vs_unbox_int (local.get $g))))
(func $vs_vf_poll_b (param $g i32) (result i32)
  (call {box_idx} (call $vs_vfuture_poll (call $vs_unbox_int (local.get $g)))))
(func $vs_vf_await_b (param $g i32) (param $ms i32) (result i32)
  (call {box_idx} (call $vs_vfuture_await (call $vs_unbox_int (local.get $g)) (call $vs_unbox_int (local.get $ms)))))
(func $vs_vf_claim_b (param $g i32) (param $st i32) (result i32)
  (call {box_idx} (call $vs_vfuture_claim_ok (call $vs_unbox_int (local.get $g)) (call $vs_unbox_int (local.get $st)))))
(func $vs_vf_result (param $g i32) (result i32)
  (i32.load offset=8 (call $slot_mbox (call $vs_unbox_int (local.get $g)))))   ;; a raw read of the slot's word: the value is held by the slot (the task's hold) until a join claims it; the take is the join's (once)
(func $vs_vf_resolve_b (param $g i32) (param $v i32) (result i32)
  (call {box_idx} (call $vs_vfuture_resolve (call $vs_unbox_int (local.get $g)) (local.get $v))))
(func $vs_vf_cancel_b (param $g i32) (result i32)
  (call {box_idx} (call $vs_vfuture_cancel (call $vs_unbox_int (local.get $g)))))
(func $vs_vf_signal_b (result i32)
  (call {box_idx} (call $vs_signal_new)))
(func $vs_vf_claim1_b (param $g i32) (result i32)
  ;; the one-argument claim of a corpus that predates L13 C17's two-argument shape (the committed builder's core.vs
  ;; prog-h-vfuture-deref-slot reads `(= res -1)`): claim the slot in whatever settled state it holds and answer its
  ;; result word, or -1 (boxed) when it is not settled or another claimer won
  (local $h i32) (local $mbox i32) (local $w i32) (local $g3 i32) (local $res i32)
  (local.set $h (call $vs_unbox_int (local.get $g)))
  (local.set $mbox (call $slot_mbox (local.get $h)))
  (local.set $g3 (call $handle_gen3 (local.get $h)))
  (local.set $w (i32.atomic.load (local.get $mbox)))
  (if (i32.or (i32.ne (i32.and (local.get $w) (i32.const -8)) (local.get $g3))
              (i32.eqz (call $settled (i32.and (local.get $w) (i32.const 7)))))
    (then (return (call {box_idx} (i32.const -1)))))
  (local.set $res (i32.load offset=8 (local.get $mbox)))
  (if (i32.ne (i32.atomic.rmw.cmpxchg (local.get $mbox) (local.get $w) (local.get $g3)) (local.get $w))
    (then (return (call {box_idx} (i32.const -1)))))
  {take_res}
  (drop (memory.atomic.notify (local.get $mbox) (i32.const -1)))
  (local.get $res))
(func $vs_vf_yield_b (param $v i32) (result i32)
  (call {box_idx} (call $vs_mesh_yield (local.get $v))))
(func $vs_vf_pool_size_b (result i32)
  (call {box_idx} (i32.atomic.load (i32.const {nw_addr}))))
(func $vs_vf_rethrow (param $p i32) (result i32)
  ;; throw a task's stored exception payload again, as it came (the throw tag's payload: a 'vsx ' marker, or a trip)
  (throw 0 (local.get $p)))
(func $vs_vf_tid_b (result i32)
  (call {box_idx} (global.get $vs_tid)))
"""


def check_setter_exports(wat, spans):
    """The pair link exports the four thread-id setters (C9). A missing export is fatal, and so is an export whose body
    is `unreachable` (the link's stub: the chain's builder emits the real ones, L02 C7): a host that never calls a stub
    runs with that owner guard silently off (Act 5 BUILD 3b, X3b / U10 (2) — it used to warn and drop the name)."""
    have = dict((n, int(i)) for n, i in re.findall(r'\(export "([^"]+)" \(func (\d+)\)', wat))
    missing = [n for n in SETTER_EXPORTS if n not in have]
    if missing:
        print(f'error: thread-id setter export(s) missing from linked module: {missing}; rebuild with a builder '
              f'that exports the setters (C7/C9)', file=sys.stderr)
        sys.exit(1)
    real = [n for n in SETTER_EXPORTS if not is_stub(wat, have[n], spans)]
    stubs = [n for n in SETTER_EXPORTS if n not in real]
    if stubs:
        print(f'error: thread-id setter(s) that are bare `unreachable` stubs in this link: {stubs}; refusing the '
              f'link (a host could not publish those ids, so their owner guards would be silently off); rebuild with '
              f'a builder that links the real setters (L02 C7)', file=sys.stderr)
        sys.exit(1)
    print(f'thread-id setter exports present: {SETTER_EXPORTS}; real: {real}', file=sys.stderr)
    return real


def _zero_arity_i32(wat, fidx):
    """True when func fidx's header line declares no parameters and a single i32 result (wasm2wat output
    carries the signature inline next to its `(type N)`)."""
    st = wat.find(f'(func (;{fidx};)')
    if st < 0:
        return False
    line = wat[st:wat.find('\n', st)]
    return '(param' not in line and '(result i32)' in line


def resolve_release(wat, names_path, spans):
    """The worker-exit release hook, alloc_release_thread_pages (L03 C19): the index of the kernel function in
    THIS linked module, and how it was resolved -- or (None, None). The names sidecar carries no kernel names
    by design (L05: no reliance on .names for kernel functions), so the channels are, in order: a names entry
    under any spelling (a builder whose names do carry it); the module's own export of the name -- the channel
    the thread-id setters and ks_sync resolve through, written by boot.vs's program-link export writer; and the
    program-runtime row every link carries for the hook, `program/prog:vs.core/rt-alloc-release-pages`, whose
    body is (cbox_i32 (kernel/alloc_release_thread_pages)): when that row is a live function here, its one
    non-box call target IS the kernel function, read out of this module's own call graph and shape-checked
    (the row non-stub, exactly the two calls, the target 0-arity/i32 and non-stub). A stub row (the program
    never calls the hook) resolves nothing: no sound identification exists in the artifact, and the caller
    keeps the loud warning rather than guessing an index."""
    for spelling in ('alloc_release_thread_pages', 'vs.kernel/alloc_release_thread_pages',
                     'vs.kernel.wasm.alloc/alloc_release_thread_pages'):
        found = find_all_funcs(names_path, spelling)
        if found:
            return found[0], 'names file'
    m = re.search(r'\(export "alloc_release_thread_pages" \(func (\d+)\)\)', wat)
    if m and not is_stub(wat, int(m.group(1)), spans):
        return int(m.group(1)), 'module export'
    wrap = find_func(names_path, 'program/prog:vs.core/rt-alloc-release-pages')
    if wrap is not None and not is_stub(wat, wrap, spans):
        box = find_func(names_path, 'program/leg:runtime.box-i32')
        calls = [int(x) for x in re.findall(r'\bcall (\d+)', func_body(wat, wrap, spans) or '')]
        targets = sorted(set(calls))
        if box is not None and len(calls) == 2 and len(targets) == 2 and box in targets:
            cand = targets[0] if targets[1] == box else targets[1]
            if _zero_arity_i32(wat, cand) and not is_stub(wat, cand, spans):
                return cand, 'program-runtime row rt-alloc-release-pages'
    return None, None


def boot_split(wat, names_path, area, cap):
    """THE BOOT SNAPSHOT (race-nk, 2026-11-17; probe specs/fold-fix/race-nk/snap/snapgen.py). A linked `_start` is a
    prologue, a try_table whose body is the leaf relocations and the core forms, then `call run-begin`, the program's own
    forms and at-exit, and the handler. Two exports over the same prologue and handler split it at that call: `vs_boot`
    (everything before run-begin, then every mutable global stored at `area`, 8 bytes a slot) and `vs_run` (run-begin
    onward); `vs_restore` loads the globals back. `_start` is untouched. A host that maps a post-boot memory image over a
    fresh instance, calls vs_thread_init, vs_restore and vs_run, runs the program without its boot. MEASURED on the
    probe: hello 25-45 -> 5-7 ms; vanilla_stream v500k output = cfast's at 1 and 4 workers; the boot reads no
    argument, but it DOES read the environment (boot.vs enc-policy! / switch-env!: VS_SLAB_ENCRYPT, VS_EVE_DOORBELL,
    VS_CACHE_PATH and THE SWITCHES — CORRECTED 2026-11-16 8:20 PM ET: the probe's marker-string test saw none because
    none was set), so a host keys its image by that environment and takes none under encryption (src/term/hosts/c/mesh.c,
    THE BOOT SNAPSHOT); two boots differ only by the kernel's page-CID salt (boot.vs: 32 bytes of random_get) and the
    CIDs salted with it, so a snapshot carries its run's salt.
    Returns (wat, sidecar entry); a _start of any other shape is left as it is (entry None)."""
    rb = None
    for l in open(names_path):
        a = l.rstrip('\n').split('\t')
        if len(a) == 2 and a[0].isdigit() and a[1] == 'vs.core/prog--vs--run-begin--0':
            rb = int(a[0]); break
    m = re.search(r'\(export "_start" \(func (\d+)\)\)', wat)
    if rb is None or not m:
        print('boot snapshot: no run-begin or no _start export — not split', file=sys.stderr)
        return wat, None
    si = int(m.group(1))
    L = wat.split('\n')
    s = next((i for i, l in enumerate(L) if l.startswith(f'  (func (;{si};) ')), None)
    if s is None:
        return wat, None
    e = next(i for i in range(s + 1, len(L)) if L[i].startswith('  ('))
    body = L[s:e]
    sp = [i for i, l in enumerate(body) if l == f'        call {rb}']
    cat = [i for i, l in enumerate(body) if l.strip().startswith('(catch ')]
    if len(sp) != 1 or len(cat) != 1 or not body[1].strip().startswith('(local'):
        print(f'boot snapshot: _start is not the linked shape (run-begin calls {len(sp)}) — not split', file=sys.stderr)
        return wat, None
    sp, cat = sp[0], cat[0]
    # the run-begin call itself goes into vs_boot when its result is dropped (the linked shape): run-begin is
    # rt-hold-reset (every region hold count written 0, kernel eve_hold_reset) and the mesh rows' no-op hold/take of nil —
    # it reads no argument, no environment and no clock, and nothing runs between it and the snapshot, so the image holds
    # the zeros a restored run would write. MEASURED (race-nk 2026-11-16, perf over 25 m5 repeat runs): run-begin was 11%
    # of the program's wasm time on every run.
    cut = sp + 2 if sp + 1 < len(body) and body[sp + 1].strip() == 'drop' else sp
    tend = next((i for i in range(sp, len(body)) if body[i] == '      end'), None)
    if tend is None:
        return wat, None
    gl = [(m.group(1), m.group(2)) for m in re.finditer(r'^  \(global (\(;\d+;\)|\$\S+) \(mut (i32|i64|f32|f64)\)', wat, re.M)]
    if len(gl) > cap:
        print(f'boot snapshot: {len(gl)} mutable globals past the {cap} slots reserved — not split', file=sys.stderr)
        return wat, None
    ref = lambda g: g[2:-2] if g.startswith('(;') else g
    sv, ld = [], []
    for k, (g, ty) in enumerate(gl):
        a = area + 8 * k
        sv.append(f'    ({ty}.store (i32.const {a}) (global.get {ref(g)}))')
        ld.append(f'    (global.set {ref(g)} ({ty}.load (i32.const {a})))')
    fn = (['  (func $vs_snap_save', *sv, '  )', '  (func $vs_snap_load', *ld, '  )',
           '  (func $vs_restore (export "vs_restore") (call $vs_snap_load))',
           '  (func $vs_boot (export "vs_boot")', body[1], *body[2:cut],
           '        call $vs_snap_save', '        return', *body[tend:]] +
          ['  (func $vs_run (export "vs_run")', body[1], *body[2:cat + 1], *body[cut:]])
    last = max(i for i, l in enumerate(L) if l.strip())
    L = L[:last] + [L[last].rstrip()[:-1]] + fn + [')']
    print(f'boot snapshot: _start {si} split {"after" if cut > sp else "at"} run-begin ({rb}); {len(gl)} mutable globals at {area}', file=sys.stderr)
    return '\n'.join(L), {'globals': len(gl), 'area': area, 'exports': ['vs_boot', 'vs_run', 'vs_restore']}


def port_prims(port_path, rows, tcb_base, bump_target, img):
    """THE PORT'S PARITY (docs/mesh-in-the-link.md, change 12; VS_MESH_PRIMS=<module.wat>): the mesh primitives from the
    link-parametric module — src/vs/kernel/wasm/mesh.vs emitted, or the standalone text it was converted from — as the
    fields this transform appends, with what THE LINK will write written here instead: each `program` / `kernel` import
    becomes the program's function index (`rows`, the indices main() resolved), the `link` imports image-publish /
    image-adopt the image's stores and loads, the three link globals' inits tcb_base / bump_target / the image count, the
    tag the program's tag 0; the memory import and the `mesh:` exports (the re-point table, which main()'s rewires by
    name serve here) are dropped. Every row must resolve: the port links only the current corpus."""
    text = open(port_path).read().strip()
    assert text.startswith('(module') and text.endswith(')'), f'{port_path}: not a (module …) text'
    text = re.sub(r';;[^\n]*', '', text[len('(module'):-1])   # its comments: a field's text is cut by balance below

    def end_of(i):   # the index past the s-expression opening at text[i]
        d = 0
        while True:
            c = text[i]
            if c == '(':
                d += 1
            elif c == ')':
                d -= 1
                if d == 0:
                    return i + 1
            elif c == '"':
                i = text.index('"', i + 1)
            i += 1
    fields, i = [], 0
    while True:
        i = text.find('(', i)
        if i < 0:
            break
        j = end_of(i)
        fields.append(text[i:j])
        i = j
    subs, absent, tags, link, kept, nhooks = [], [], [], {}, [], 0
    for f in fields:
        m = re.match(r'\(import "(\w+)" "([^"]+)" \((func|memory|tag)\s*(\$[^\s()]+)?', f)
        if m:
            mod, field, kind, name = m.groups()
            if kind == 'tag':
                tags.append(name)
            elif kind == 'func' and mod == 'link':
                link[field] = name
            elif kind == 'func':
                idx = rows.get(field if mod == 'program' else f'{mod}/{field}')
                # a row this program does not carry (prims() emits no call of it): a dropped call of it is no call;
                # THE LINK roots every row the module imports, so there it always resolves
                (absent if idx is None else subs).append((name, f'{mod}/{field}' if idx is None else str(idx)))
            continue
        m = re.match(r'\(tag (\$[^\s()]+)', f)
        if m:
            tags.append(m.group(1))
            continue
        if re.match(r'\(export "mesh:', f):
            nhooks += 1
            continue
        kept.append(f)
    text = '\n'.join(kept)
    for name, idx in subs:
        text = re.sub(r'\b(call|return_call) ' + re.escape(name) + r'(?![\w.:/$?*!-])', r'\1 ' + idx, text)
    for name, row in absent:
        text = re.sub(r'\(drop \(call ' + re.escape(name) + r'\)\)', '(nop)', text)
        if re.search(re.escape(name) + r'(?![\w.:/$?*!-])', text):
            print(f'FATAL: VS_MESH_PRIMS: the port calls {row}, which this program does not resolve', file=sys.stderr)
            sys.exit(1)
    for t in tags:
        text = re.sub(r'\b(throw|catch) ' + re.escape(t) + r'(?![\w.:/$?*!-])', r'\1 0', text)
    publish = ' '.join(f'(i32.store (i32.const {tcb_base + IMAGE + 4 * k}) (global.get {g}))' for k, g in enumerate(img))
    adopt = ' '.join(f'(global.set {g} (i32.load (i32.const {tcb_base + IMAGE + 4 * k})))' for k, g in enumerate(img))
    for field, code in (('image-publish', publish), ('image-adopt', adopt)):
        nm = link.get(field)
        assert nm, f'{port_path}: no link/{field} import'
        text = re.sub(r'\(call ' + re.escape(nm) + r'\)', f'(block {code})', text)
        text = re.sub(r'\bcall ' + re.escape(nm) + r'(?![\w.:/$?*!-])', f'block {code} end', text)
    for g, v in (('$vs_tcb_base', tcb_base), ('$vs_tcb_bump', bump_target), ('$vs_image_n', len(img))):
        text, n = re.subn(r'\(global ' + re.escape(g) + r' i32 \(i32\.const 0\)\)', f'(global {g} i32 (i32.const {v}))', text)
        assert n == 1, f'{port_path}: link global {g} not found once ({n})'
    nhooks += len(re.findall(r'\(export "mesh:[^"]+"', text))
    text = re.sub(r' ?\(export "(mesh:[^"]+|ks_lowered)"\)', '', text)   # inline: the re-point table; K1's marker
    left = [n for n in list(link.values()) + tags if re.search(re.escape(n) + r'(?![\w.:/$?*!-])', text)]
    assert not left and '(import ' not in text, f'{port_path}: unresolved link inputs {left[:4]}'
    print(f'mesh primitives: the port {port_path} ({len(subs)} rows, {nhooks} mesh: hooks, image {len(img)})',
          file=sys.stderr)
    return text


def main():
    wasm_path, names_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
    workdir = os.path.dirname(os.path.abspath(out_path))
    wat_path = os.path.join(workdir, os.path.basename(out_path) + '._tmp.wat')

    subprocess.run(['wasm2wat', '--enable-threads', '--enable-exceptions',
                    '--no-debug-names', wasm_path, '-o', wat_path], check=True)
    with open(wat_path) as f:
        wat = f.read()
    note_typed_instances(wat)
    spans = func_spans(wat)

    img, start_idx, mixed, excluded = image_globals(wat, spans, global_names_from_wasm(wasm_path), reloc_chunks(names_path))
    if mixed:
        print(f'note: {len(mixed)} global(s) set by _start AND by other functions are per-thread state, not image '
              f'members: {mixed[:12]}', file=sys.stderr)
    if excluded:
        print(f'B7: excluded {len(excluded)} ThreadUnsafe_ global(s) from the globals image (per-instance state, '
              f'never adopted): {excluded[:12]}', file=sys.stderr)
    assert not (set(excluded) & set(img)), 'B7: a ThreadUnsafe_ global entered the globals image'
    print(f'globals image: {len(img)} relocated-leaf globals (set only by _start, func {start_idx})', file=sys.stderr)

    n_snap = len(re.findall(r'^  \(global (?:\(;\d+;\)|\$\S+) \(mut ', wat, re.M)) + SNAP_SPARE
    tcb_base, bump_target, max_end, size = place_tcb(wasm_path, len(img), n_snap)
    print(f'max active data end: {max_end}; TCB_BASE={tcb_base} (+{tcb_base - max_end}); TCB_SIZE={size}; '
          f'REGION_CTR bump target={bump_target}', file=sys.stderr)

    m = re.search(r'\(memory \([;]0[;]\) (\d+) (\d+) shared\)', wat)
    if not m:
        print('no shared memory definition found', file=sys.stderr)
        sys.exit(1)
    mem_decl = m.group(0)
    mem_initial, mem_maximum = int(m.group(1)), int(m.group(2))
    wat = wat.replace('  ' + mem_decl + '\n', '', 1)
    imports = list(re.finditer(r'^  \(import .*$', wat, re.M))
    last_import_end = imports[-1].end()
    wat = wat[:last_import_end] + f'\n  (import "env" "memory" {mem_decl})' + wat[last_import_end:]
    spans = func_spans(wat)

    # THE HOOKS MUST BE CALLS (L05 M1): a live caller that does not call its hook carries the placeholder's constant, and
    # the program would run on the mesh with that path serial or spinning (the committed builder's core.vs: `@` of a mesh
    # future polled an inlined -1 until out of memory). FATAL, naming each pair; VS_MESH_ALLOW_INLINED_HOOKS=1 (the
    # harness's, which then judges each row by the paths it needs) makes it a warning.
    bad = inlined_hooks(wat, names_path, spans)
    if bad:
        lst = ', '.join(f'{c} -> {h}' for h, c in bad)
        if os.environ.get('VS_MESH_ALLOW_INLINED_HOOKS') == '1':
            print(f'warning: inlined mesh hooks (caller -> hook, no call): {lst}', file=sys.stderr)
        else:
            print(f'FATAL: the program\'s corpus inlined {len(bad)} mesh hook(s) into their callers (caller -> hook): '
                  f'{lst}. A builder whose core.vs / thread.vs define a hook before a caller cannot run that path on the '
                  f'mesh (vs/scripts/check-mesh-hooks); VS_MESH_ALLOW_INLINED_HOOKS=1 transforms anyway.',
                  file=sys.stderr)
            sys.exit(3)

    # the 0-arity closure dispatcher the worker invokes: the program's own apply-value-0 leg
    invoke_idx = find_func(names_path, 'program/leg:utility.apply-value-0')
    if invoke_idx is None:
        print('could not find program/leg:utility.apply-value-0 (the closure dispatcher)', file=sys.stderr)
        sys.exit(1)
    print(f'invoke dispatcher: {invoke_idx}', file=sys.stderr)

    release_idx, release_how = resolve_release(wat, names_path, spans)
    if release_idx is None:
        print('warning: alloc_release_thread_pages does not resolve in this link (no names entry, no module '
              'export, and the program-runtime row rt-alloc-release-pages absent or a stub); vs_worker_loop '
              'shutdown branch emits no release call (C19 stays red until the link exports the hook)',
              file=sys.stderr)
    else:
        print(f'worker-exit release: alloc_release_thread_pages = func {release_idx} (via {release_how})',
              file=sys.stderr)
    # L04 MF1 round 4 (MF-2): the worker task's UNIT. A link names its PROGRAM rows (`program/prog:<ns>/<name>`: the builder's program-runtime
    # exports, wholesale — measured on the committed builder's names: every `prog:` export of its program-runtime has a row) and does NOT name
    # kernel functions (no name section: abi.md I2), so the round-2b/3 lookup of the kernel spelling (`eve_hold_mark`, 0 of 5,673 rows
    # of a real link) never fired. The unit's rows are program-runtime's `prog:vs.core/rt-unit-begin` () -> i32 (a mark: kernel
    # eve_hold_mark, boxed) and `prog:vs.core/rt-unit-end` (i32) -> i32 (kernel eve_hold_release_to), the very rows THE LINK's form-end,
    # task-run! and serve call on main. Looked up as program rows first (the live definition, never a stub, the arities checked),
    # then — kept for a names file that does carry kernel names — the kernel's own spelling.
    hold_mark_idx = hold_rel_idx = None
    for spelling, arity, which in (('program/prog:vs.core/rt-unit-begin', 0, 'mark'), ('program/prog:vs.core/rt-unit-end', 1, 'rel')):
        ri = find_func(names_path, spelling)
        if ri is None:
            continue
        if is_stub(wat, ri, spans) or orig_nparams(wat, ri) != arity:
            print(f'note: {spelling} is a stub or does not take {arity} i32 parameter(s) ({orig_nparams(wat, ri)}): not used as the task unit',
                  file=sys.stderr)
            continue
        if which == 'mark':
            hold_mark_idx = ri
        else:
            hold_rel_idx = ri
    if hold_mark_idx is None or hold_rel_idx is None:
        hold_mark_idx = hold_rel_idx = None
        for spelling in ('eve_hold_mark', 'vs.kernel/eve_hold_mark', 'vs.kernel.wasm.eve/eve_hold_mark'):
            found = find_all_funcs(names_path, spelling)
            if found:
                hold_mark_idx = found[0]
                break
        for spelling in ('eve_hold_release_to', 'vs.kernel/eve_hold_release_to', 'vs.kernel.wasm.eve/eve_hold_release_to'):
            found = find_all_funcs(names_path, spelling)
            if found:
                hold_rel_idx = found[0]
                break
    if hold_mark_idx is None or hold_rel_idx is None:
        hold_mark_idx = hold_rel_idx = None
        print('warning: program/prog:vs.core/rt-unit-begin / rt-unit-end (and eve_hold_mark / eve_hold_release_to) not in names file; a worker '
              'task is not a hold unit (L04 MF1: a binding hold a task\'s unwinding skipped, and every closure capture hold a worker makes, '
              'stays held for the pool\'s life — a leak, never a use-after-free; the rows arrive with a builder whose program-runtime carries them)',
              file=sys.stderr)
    else:
        print(f'worker task unit: mark {hold_mark_idx} release {hold_rel_idx}', file=sys.stderr)
    # U0 (perf-1brc-vanilla, 2026-10-25): the rows that carry a task's result across its unit's end (prims: res_end /
    # take_join, take_claim) and let a posted closure go after its run (clo_release). Each is looked up on its own (G1 Y2b:
    # before, neither was used unless both linked); the hold itself also has rt-mesh-hold below.
    endhold_idx = take_idx = None
    ri = find_func(names_path, 'program/prog:vs.core/rt-unit-end-hold')
    if hold_mark_idx is not None and ri is not None and not is_stub(wat, ri, spans) and orig_nparams(wat, ri) == 2:
        endhold_idx = ri
    rj = find_func(names_path, 'program/prog:vs.core/rt-take')
    if rj is not None and not is_stub(wat, rj, spans) and orig_nparams(wat, rj) == 1:
        take_idx = rj
    print(f'worker task result: unit-end-hold {endhold_idx} take {take_idx}', file=sys.stderr)
    if take_idx is None:
        print('note: program/prog:vs.core/rt-take not in names file (or a stub): what a slot holds (a task result, a posted '
              'closure) is never let go — a leak, never a use-after-free (thread.vs mesh-spawn* roots the row in every '
              'vs.thread program)', file=sys.stderr)
    # THE COMPOSITION (Oct 25 23:24): the leg rows (L24 K4's scope discipline + binding-hold release) and the
    # spawn-hold row. rt-mesh-hold is the slot's standalone hold (prims: clo_hold, yield_hold, resolve_hold, and res_end
    # when rt-unit-end-hold is not linked), and no mesh take is wired anywhere: every take is rt-take above.
    mesh_hold_idx = None
    ri = find_func(names_path, 'program/prog:vs.core/rt-mesh-hold')
    if ri is not None and not is_stub(wat, ri, spans) and orig_nparams(wat, ri) == 1:
        mesh_hold_idx = ri
        print(f'the spawn hold: rt-mesh-hold {mesh_hold_idx}', file=sys.stderr)
    else:
        print('warning: program/prog:vs.core/rt-mesh-hold not in names file (or a stub): a posted closure is not held '
              'at spawn — a spawn whose scope tosses before the worker runs it can deliver a freed closure (L24 K4 input '
              'side, MEASURED 2026-10-24)', file=sys.stderr)
    ls_idx = find_func(names_path, 'program/leg:r.ls')
    so_idx = find_func(names_path, 'program/leg:r.so')
    sc_idx = find_func(names_path, 'program/leg:r.sc')
    if so_idx is not None and (is_stub(wat, so_idx, spans) or orig_nparams(wat, so_idx) != 0): so_idx = None
    if sc_idx is not None and (is_stub(wat, sc_idx, spans) or orig_nparams(wat, sc_idx) != 2): sc_idx = None
    if ls_idx is not None and (is_stub(wat, ls_idx, spans) or orig_nparams(wat, ls_idx) != 2):
        ls_idx = None
    if so_idx is None or sc_idx is None:
        print('note: program/leg:r.so / leg:r.sc not in names file (or stubs): a worker task runs with no scope of its '
              'own — its temporaries reach the worker run\'s keep and are never tossed (L24 r5a)', file=sys.stderr)
    else:
        print(f'the leg scope: open {so_idx} close {sc_idx}', file=sys.stderr)
    ks_idx = None
    mexp = re.search(r'\(export "ks_sync" \(func (\d+)\)\)', wat)
    if mexp:
        ks_idx = int(mexp.group(1))
    else:
        print('note: no ks_sync export in this link; the keystream flag is not synced on workers (C12: a link that '
              'exports ks_sync makes the adopt call it)', file=sys.stderr)
    cancel_throw = find_func(names_path, 'vs.core/prog-h-future-cancelled-throw')
    if cancel_throw is not None and is_stub(wat, cancel_throw, spans):
        cancel_throw = None
    if cancel_throw is None:
        print('note: vs.core/prog-h-future-cancelled-throw absent or a stub: a raw join of a cancelled slot answers '
              'nil (the corpus helper arrives with the chain)', file=sys.stderr)

    wat = wat.rstrip()
    assert wat.endswith(')')
    if os.environ.get('VS_MESH_PRIMS'):
        # THE PORT'S PARITY (docs/mesh-in-the-link.md, change 12): the primitives from the link-parametric module
        # (src/vs/kernel/wasm/mesh.vs, emitted) in place of prims() / vfuture_box_prims(), its link inputs written here
        spans = func_spans(wat)
        box_idx = box_i32_idx(wat, names_path, spans)
        rows = {'leg:utility.apply-value-0': invoke_idx, 'leg:runtime.box-i32': box_idx,
                'kernel/alloc_release_thread_pages': release_idx, 'kernel/ks_sync': ks_idx,
                'vs.core/prog-h-future-cancelled-throw': cancel_throw, 'prog:vs.core/rt-unit-begin': hold_mark_idx,
                'prog:vs.core/rt-unit-end': hold_rel_idx, 'prog:vs.core/rt-unit-end-hold': endhold_idx,
                'prog:vs.core/rt-take': take_idx, 'prog:vs.core/rt-mesh-hold': mesh_hold_idx,
                'leg:r.ls': ls_idx, 'leg:r.so': so_idx, 'leg:r.sc': sc_idx}
        body = port_prims(os.environ['VS_MESH_PRIMS'], rows, tcb_base, bump_target, img)
        wat = wat[:-1].rstrip() + '\n' + body + ')\n'
    else:
        wat = wat[:-1].rstrip() + '\n' + prims(invoke_idx, tcb_base, bump_target, img, release_idx, ks_idx,
                                               cancel_throw, hold_mark_idx, hold_rel_idx, endhold_idx, take_idx, mesh_hold_idx, ls_idx=ls_idx, so_idx=so_idx, sc_idx=sc_idx) + ')\n'
        spans = func_spans(wat)
        box_idx = box_i32_idx(wat, names_path, spans)
        take1 = ''
        if take_idx is not None and mesh_hold_idx is not None:   # the same pairing prims() takes under (take_ok)
            take1 = (f'(if (i32.le_u (i32.sub (i32.and (local.get $w) (i32.const 7)) (i32.const 3)) (i32.const 1)) '
                     f'(then (drop (call {take_idx} (local.get $res)))))')
        wat = wat.rstrip()[:-1].rstrip() + '\n' + vfuture_box_prims(box_idx, tcb_base + T_NW, take1) + ')\n'

    # --- vs.thread/thread-future: legacy thread.vs (the leg ends with the closure dispatcher's call) spawns a
    # BOXED handle; a thread.vs that delegates to the core row needs no rewire.
    tf_idxs = find_all_funcs(names_path, 'vs.base.thread/thread-future')
    rewired = 0
    for fidx in tf_idxs:
        wat2 = rewire_future_arity(wat, fidx, invoke_idx, '$vs_vf_spawn_b')
        if wat2 is None:
            continue
        wat = wat2
        rewired += 1
    if rewired:
        print(f'rewired {rewired} legacy thread-future arities -> $vs_vf_spawn_b: {tf_idxs}', file=sys.stderr)
    else:
        print(f'thread-future legs {tf_idxs}: none ends with the closure dispatcher (the core row serves them)',
              file=sys.stderr)

    refset = [None]   # rewire's note: the indices the module calls or tables (one scan, below)

    def rewire(target, header, body, quiet=False):
        nonlocal wat
        idx = find_func(names_path, target)
        if idx is None:
            if not quiet:
                print(f'{target} not in names; skipping rewire', file=sys.stderr)
            return None
        want = len(re.findall(r'\bi32\b', header.split('(result')[0]))
        have = orig_nparams(wat, idx)
        if have != want:
            print(f'FATAL: {target} (func {idx}) takes {have} argument(s) in this program, the rewire {want}: a '
                  f'corpus whose helper shape this transform does not know', file=sys.stderr)
            sys.exit(1)
        wat2 = replace_func(wat, idx, f'(func (;{idx};){header}\n{body})')
        if wat2 is None:
            print(f'FATAL: func {idx} ({target}) not found in wat', file=sys.stderr)
            sys.exit(1)
        wat = wat2
        # the note's question — is idx called or in a table — answered from ONE scan of the module, taken at the first
        # rewire (a rewire replaces its target's own body; the bodies it writes call $vs_* helpers by name, so no other
        # function's references move). MEASURED before (cProfile, a hello's 1.4 MB module): two whole-text regexes a
        # rewire, 9,633 findall calls, 2.9 s of the transform's 7.6
        if refset[0] is None:
            refset[0] = set(int(n) for n in re.findall(r'\bcall (\d+)\b', wat))
            for line in re.findall(r'\(elem[^\n]*', wat):
                refset[0].update(int(n) for n in re.findall(r'\b(\d+)\b', line))
        refs = idx in refset[0]
        print(f'rewired {target} (func {idx}){"" if refs else " -- note: no call site and no table entry in this program (unused here, or inlined into every caller, which a rewire cannot reach)"}',
              file=sys.stderr)
        return idx

    # --- vs.thread/thread-join: the identity stub becomes a join
    tj = find_func(names_path, 'vs.base.thread/thread-join')
    if tj is not None:
        code = code_lines(func_body(wat, tj))
        if code in (['local.get 0)'], ['local.get 0', ')']) or is_stub(wat, tj):
            rewire('vs.base.thread/thread-join', ' (param i32) (result i32)', '    local.get 0\n    call $vs_vf_join_b')
            print('thread-join: legacy identity stub -> $vs_vf_join_b (rethrows a thrown payload)', file=sys.stderr)
        else:
            print('thread-join: not the identity stub; left to the corpus', file=sys.stderr)

    # --- the worker loop and worker id
    rewire('vs.base.thread/thread-worker-loop', ' (result i32)',
           '    (if (i32.eqz (global.get $vs_tid)) (then (return (i32.const 0))))\n'
           '    (drop (call $vs_worker_loop (i32.const 0) (i32.sub (global.get $vs_tid) (i32.const 1))))\n'
           '    i32.const 0')

    # --- the auto-parallel engine's three prims: boxed handles
    rewire('vs.core/prog-h-future-spawn', ' (param i32) (result i32)', '    local.get 0\n    call $vs_vf_spawn_b')
    rewire('vs.core/prog-h-future-join', ' (param i32) (result i32)', '    local.get 0\n    call $vs_vf_join_b')
    rewire('vs.core/prog-h-worker?', ' (result i32)',
           '    (select (i32.const 1) (i32.const 0) (global.get $vs_tid))')
    rewire('vs.core/prog--available-processors--0', ' (result i32)',
           f'    (i32.atomic.load (i32.const {tcb_base + T_NW}))\n    call {box_idx}')

    # --- the vfuture / mesh helpers core.vs and thread.vs call (HOOKS, module level: also read by
    # vs/scripts/check-mesh-hooks)
    table = [(n, w, k) for n, (w, k) in HOOKS.items()]
    # the claim's shape follows the program's corpus: two arguments (slot, polled state) answering a flag (L13 C17), or
    # the one-argument shape of a corpus before it, answering the result word or -1
    ci = find_func(names_path, 'vs.core/prog-h-vfuture-slot-claim')
    if ci is not None and orig_nparams(wat, ci) == 1:
        table = [(n, '$vs_vf_claim1_b', 1) if n == 'vs.core/prog-h-vfuture-slot-claim' else (n, w, k)
                 for n, w, k in table]
        print('prog-h-vfuture-slot-claim takes one argument in this corpus: the result-word claim', file=sys.stderr)
    for vs_name, wat_name, nargs in table:
        params = ' '.join(['i32'] * nargs)
        header = (f' (param {params})' if nargs else '') + ' (result i32)'
        body = '\n'.join([f'    local.get {i}' for i in range(nargs)] + [f'    call {wat_name}'])
        rewire(vs_name, header, body, quiet=True)

    spans = func_spans(wat)
    real_setters = check_setter_exports(wat, spans)

    wat, snap = boot_split(wat, names_path, tcb_base + snap_offset(len(img)), n_snap)

    with open(wat_path, 'w') as f:
        f.write(wat)
    # wabt's wat2wasm (the pinned 1.0.39) first; when it is absent or aborts — the npm package's Emscripten build aborts
    # on a whole program's WAT (`RuntimeError: Aborted()` at 15 MB, MEASURED 2026-11-06 on a 100,000-row pmap program;
    # toolchain/dsl-backend-parity names the same limit past ~140 nested folded if/else) — the wasmtime package's own
    # assembler (`wasmtime.wat2wasm`, the engine's `wat` crate: 0.2 s on that WAT) assembles it. The bytes may encode
    # differently (LEB widths); the module is the same, and vs-mesh only instantiates it. Named on stderr when it runs.
    try:
        subprocess.run(['wat2wasm', '--enable-threads', '--enable-exceptions', wat_path, '-o', out_path], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (subprocess.CalledProcessError, FileNotFoundError) as e:
        import wasmtime
        with open(wat_path, 'r') as f:
            binary = wasmtime.wat2wasm(f.read())
        with open(out_path, 'wb') as f:
            f.write(binary)
        print(f'transform: wabt wat2wasm unavailable or aborted ({type(e).__name__}); assembled by wasmtime.wat2wasm', file=sys.stderr)
    os.unlink(wat_path)

    sidecar = {'tcb_base': tcb_base,
               'tcb_size': size,
               'max_data_end': max_end,
               'region_ctr_target': bump_target,
               'mem_initial': mem_initial,
               'mem_maximum': mem_maximum,
               'image_globals': len(img),
               'setters': real_setters,
               'queue_capacity': QCAP,
               'max_workers': MAX_WORKERS,
               'ks_sync': ks_idx is not None,
               'snap': snap,
               'header_size': HEADER_SIZE,
               'region_size': REGION_SIZE}
    with open(out_path + '.tcb.json', 'w') as f:
        json.dump(sidecar, f)
    print(f'ok: {out_path} (sidecar: {out_path}.tcb.json)')


if __name__ == '__main__':
    main()
