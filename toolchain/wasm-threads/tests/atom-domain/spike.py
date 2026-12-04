#!/usr/bin/env python3
"""ATOM-DOMAIN SPIKE (memory-leak-hunt work, 2026-10-20) — a kernel-direct prototype. Nothing here lands; the kernel's
journal machinery (retire.vs S7) is neither used nor changed. Tooling, not product code (tooling is Python).

The operator's design, prototyped over the real kernel (fix batch 3, a1f6d508) and program runtime:
  * ATOM DOMAINS. A domain is a domain-state block in slab memory — magic 'adom', its id, ONE DOMAIN EPOCH, its reader
    pins, its slot count — plus the domain's SLOT ATOMS and its RETIRE QUEUE of [epoch offsets] entries (eve atom.cljc
    MmapAtomDomain's shape: one epoch, a retire queue, slot atoms, pins). The whole runtime is ONE domain; every
    vanilla atom is one of its slot atoms; values are shared by reference inside it (no `$`).
  * OWNERS. Every slot atom and every scope allocates under an OWNER id — the kernel's allocator id
    (alloc_set_current_thread_id), so a block's owner is its page's owner (rt_kstat_page_owner): no per-block word, no
    journal. A domain owns the owner ids id*256 .. id*256+255.
  * THE WRITE-TIME DIFF. A committed swap retires old-minus-new by VSv1's walk (memory-model.md §THE WALK): the HAMT
    nodes the new tree does not share at the same position, and the VALUE arm eve's retire-set adds — a replaced
    scalar value block is a superseded leaf, a path-copied nested map is diffed at its key, an orphaned value is freed
    minus everything the new value still reaches (eve atom.cljc map->map-retire). Only blocks whose owner resolves to
    the writing atom are queued; each queue entry carries the DOMAIN EPOCH, and is freed once no pin of the domain is
    at or below it (eve try-flush-retires!).
  * A FORM SCOPE IS AN ATOM inside the runtime domain: its temporaries are its state. PROMOTION IS ADOPTION — the
    parent stores the reference (no copy), and the scope's owner is forwarded to the adopter at toss (O(1)). THE TOSS is
    a write of the scope to just its adopted entries — the write-time diff reclaims the leftovers under the domain
    epoch — then the scope's own root and nodes are retired shallowly (adopted values are the adopter's now).
  * swap! REJECTS a value allocated in another domain, loudly (eve: "swap!: Eve value was allocated in a different
    slab domain").
  * REFERENCE COUNTS (--counting; the operator's "used by how many", 2026-10-20): a block's count is its number of
    holders, kept in a side table only while it is above one. A commit publishes what it created; a dropped reference
    releases, and a block at zero is queued with the domain epoch, its own references released in turn. Owners then
    decide only what is never freed (tables, caches) and which domain a value is in. T5 arm c and T9 run it in both
    modes.

usage: spike.py [--kernel K] [--pr P] [--counting] [test ...]   (no test names: all of them). One RESULT line per test.
"""
import ctypes, os, sys, struct, argparse, collections

HERE = os.path.dirname(os.path.abspath(__file__))
TESTS = os.path.join(HERE, "..")
sys.path.insert(0, TESTS)
import kernel_direct_pin_retire_threads as H

RUNTIME = os.path.join(HERE, "..", "..", "..", "..", "src", "vs", "kernel", "wasm", "runtime.wasm")
KERNEL = os.path.join(HERE, "..", "..", "..", "..", "src", "vs", "kernel", "wasm", "kernel.wasm")
# the cut's program runtime lands at PROGRAM_RUNTIME; on an unbuilt tree assemble it from the
# tree's program-runtime.wat with the kernel-direct rigs' wat2wasm line (threads/exceptions/multi-memory).
PROGRAM_RUNTIME = os.path.join(HERE, "..", "..", "..", "..", "src", "vs", "kernel", "wasm", "program-runtime.wasm")

MAP_LO = struct.unpack("<i", b"\x99\x99\x99\x99")[0]
NODE_LO = struct.unpack("<i", b"\xdd\xdd\xdd\xdd")[0]
TAG_MAP, TAG_BITMAP, TAG_STRUCT, TAG_SHAPE = 237, 1, 0x1A, 0x1D
RTYP = 1887007858
ATOM_LO = struct.unpack("<i", b"\xd6\xd6\xd6\xd6")[0]
COUNTING = False                                           # --counting: every domain frees by reference counts
DEFERRED = False                                           # --deferred-release (with --counting): gaps.py G1's fix
EMPTY = 0


class ForeignDomainValue(Exception):
    pass


class Slab:
    """the shared memory and the kernel rows the spike drives, per instance (thread)"""
    def __init__(self, kernel, pr, nthreads=2):
        self.W = H.World(kernel, RUNTIME, pr, nthreads)
        self.t = self.W.t
        t = self.t[0]
        self.box = t.P["leg:runtime.box-i32"]
        self.fresh_box = lambda v, th=None: (th or t).R["runtime_box_i32"](v)
        self.passoc = lambda m, k, v, th=None: (th or t).pr("rt-passoc")(m, k, v)

    def ld(self, o): return self.W.ld(o)
    def u8(self, o): return self.W.bytes_at(o, 1)[0]
    def owner(self, b): return self.t[0].K["rt_kstat_page_owner"](b)
    def is_free(self, b): return self.t[0].K["alloc_kstat_block_free"](b) == 1
    def set_owner(self, oid, th=None): (th or self.t[0]).K["alloc_set_current_thread_id"](oid)
    def map0(self, th=None): return (th or self.t[0]).pr("rt-map0")()
    def count(self, m, th=None): return self.ld((th or self.t[0]).pr("rt-count")(m) + 16)

    # ── the kernel value layout (read only) ──────────────────────────────────────────────────────────────
    def is_map(self, v): return v >= 65536 and self.ld(v) == MAP_LO and self.u8(v + 256) == TAG_MAP
    def is_struct(self, v): return v >= 65536 and self.ld(v) == 0 and self.ld(v + 16) == v and self.u8(v + 256) == TAG_STRUCT
    def slot(self, s): return self.ld(s + 16) if self.ld(s + 40) != 0 or self.ld(s + 16) != 0 else 0

    def node_parts(self, n):
        """(children offsets, [(key bytes, value slot target or None)]) of a bitmap node"""
        tag = self.u8(n + 256)
        if tag != TAG_BITMAP:
            raise RuntimeError("spike: node tag %d at %d (collision nodes are out of the spike's scope)" % (tag, n))
        dbm = self.ld(n + 261) & 0xffffffff; nbm = self.ld(n + 265) & 0xffffffff
        cc, dc = bin(nbm).count("1"), bin(dbm).count("1")
        # ExtCID v3 (A3, 2026-10-24): a child slot is the 64-B core (EXTCID_CORE), its target the inner offset at +16
        kids = [self.ld(n + 269 + 64 * i + 16) for i in range(cc)]
        kv, ents = n + 269 + 64 * cc + 16 * dc, []
        for _ in range(dc):
            kl = self.ld(kv); kb = self.W.bytes_at(kv + 4, kl); kv += 4 + kl
            vl = self.ld(kv); vt = self.ld(kv + 4 + 16) if vl == 64 else None; kv += 4 + vl   # an inline value is a 64-B slot
            ents.append((kb, vt))
        return kids, ents

    def map_child(self, m): return self.ld(m + 261 + 16)

    def map_entries(self, m):
        out = {}
        def node(n):
            if n == 0: return
            kids, ents = self.node_parts(n)
            for kb, vt in ents: out[kb] = vt
            for k in kids: node(k)
        node(self.map_child(m))
        return out

    def key_bytes(self, i):
        """the inline bytes a small-integer key is stored as (a 0 tag, then the number as a little-endian double)"""
        return b"\x00" + struct.pack("<d", float(i))

    def get(self, m, i):
        """the value block at integer key i, read from the map's own nodes (no allocation; rt-map-find mints an entry)"""
        kb = self.key_bytes(i)
        def node(n):
            if n == 0: return None
            kids, ents = self.node_parts(n)
            for k, v in ents:
                if k == kb: return v
            for c in kids:
                r = node(c)
                if r is not None: return r
            return None
        return node(self.map_child(m))

    def key_block(self, kb):
        return struct.unpack("<i", kb[16:20])[0] if len(kb) == 64 else None   # a compound key: a 64-B slot (v3)

    def reach(self, v, acc=None):
        """every block a value reaches: a map's root, nodes, key and value blocks (records: the type box and its meta),
        a slab struct's block and its ref fields' targets. Shapes and other registry rows are reached too; the owner
        filter is what keeps a write from retiring them."""
        acc = set() if acc is None else acc
        if v is None or v < 65536 or v in acc: return acc
        acc.add(v)
        if self.is_map(v):
            meta = self.ld(v + 332)   # ROOT_META_OFF (v3, hamt.vs: off 332..335); 524 was the v2 root's
            if meta >= 65536 and self.ld(meta) == RTYP:
                acc.add(meta); self.reach(self.ld(meta + 24), acc)
            def node(n):
                if n == 0 or n in acc and n != v: return
                acc.add(n)
                kids, ents = self.node_parts(n)
                for kb, vt in ents:
                    kblk = self.key_block(kb)
                    if kblk: self.reach(kblk, acc)
                    self.reach(vt, acc)
                for k in kids: node(k)
            node(self.map_child(v))
        elif self.ld(v) == ATOM_LO and self.ld(v + 4) == ATOM_LO:
            # an atom block reaches its current value (a scope-created atom's tree belongs to the scope's owner). Read as
            # an OBSERVER (the tally's seqlocked read), never through rt-atom-peek: that is a hand-out, which outside every
            # scope the run keeps for good (tally.vs tl_keep_run) — the instrument would hold what it measures
            try: val = self.t[0].K["tally_atom_value"](v)
            except KeyError: val = self.t[0].pr("rt-atom-peek")(v)       # a kernel with no tally (the spike's own runs)
            self.reach(val, acc)
        elif self.is_struct(v):
            sh = self.ld(v + 260); k = self.t[0].K
            for i in range(k["shape_count"](sh)):
                if k["shape_field_type"](sh, i) == 4:
                    self.reach(self.ld(v + 264 + k["shape_field_off"](sh, i) - 8 + 16), acc)
        return acc

    # ── THE WRITE-TIME DIFF (VSv1's walk + eve's value arm) ────────────────────────────────────────────────────
    def diff(self, old, new):
        """old-minus-new: the blocks old owns that new does not, by position (O(diff) on the node side)"""
        if old == new or old is None or old < 65536: return set()
        if not (self.is_map(old) and self.is_map(new)):
            return self.reach(old) - (self.reach(new) if new and new >= 65536 else set())
        out, orphans = {old}, []
        # positional node walk (VSv1 _collectHamtNodesAddr): each old child is paired with the new node's child at the
        # SAME bitmap bit; an equal pair is shared and never entered, an unequal one is recursed, a vanished one walked whole
        def walk(o, n):
            if o == 0 or o == n: return
            out.add(o)
            okids, _ = self.node_parts(o)
            obm = self.ld(o + 265) & 0xffffffff
            nbm = (self.ld(n + 265) & 0xffffffff) if n else 0
            nkids = self.node_parts(n)[0] if n else []
            i = 0
            for bit in range(32):
                if not obm >> bit & 1: continue
                oc = okids[i]; i += 1
                if nbm >> bit & 1:
                    nc = nkids[bin(nbm & ((1 << bit) - 1)).count("1")]
                    if nc != oc: walk(oc, nc)
                else:
                    walk(oc, 0)
        walk(self.map_child(old), self.map_child(new))
        # the value arm: keys whose value block changed or vanished
        oe, ne = self.map_entries(old), self.map_entries(new)
        for kb, ov in oe.items():
            nv = ne.get(kb, "absent")
            if nv == ov: continue
            if nv == "absent":
                kblk = self.key_block(kb)
                if kblk: orphans.append(kblk)
            if ov is None: continue
            if nv not in ("absent", None) and self.is_map(ov) and self.is_map(nv):
                out |= self.diff(ov, nv)                      # a path copy of a nested map: diffed at its key
            else:
                orphans.append(ov)
        if orphans:                                            # eve: an orphan minus everything the new value reaches
            live = self.reach(new)
            for o in orphans: out |= (self.reach(o) - live)
        return out


class Domain:
    """one atom domain: its state block (magic, id, epoch, pins) in slab memory, its slot atoms, its retire queue"""
    MAGIC = struct.unpack("<i", b"adom")[0]
    NPINS = 8

    def __init__(self, S, did, name):
        self.S, self.did, self.name = S, did, name
        S.set_owner(did * 256)                             # the domain's own owner id: its state, its table blocks
        self.state = S.t[0].K["alloc_block"](6)            # 288 B: [magic id epoch nslots pins×8 …]
        self._st(0, self.MAGIC); self._st(4, did); self._st(8, 1); self._st(12, 0)
        for i in range(self.NPINS): self._st(16 + 4 * i, 0)
        self.queue = []                                    # [(epoch, [offsets])] — eve's retire-q
        self.forward = {}                                  # adopted owner -> adopter
        self.shared = set()                                # SHARE RULE (candidate): roots another atom of the domain stores
        self.share_rule = False
        # REFERENCE COUNTS ("used by how many", the operator's 2026-10-20 design for sharing): an entry is a block's count of
        # live references (from other blocks, or an atom's slot); a block with no entry has ONE. Kept beside the blocks
        # (a side table, rule 12), never in them.
        self.counting = COUNTING
        self.deferred = DEFERRED
        self.counts = {}
        self.published = set()                             # blocks a commit has counted (the kernel: the attempt's allocation log)
        self.permanent = set()                             # owners whose blocks no atom's write frees (tables, caches)
        self.next_owner = did * 256 + 1
        self.slots = []
        self.stats = collections.Counter()
        self.freed_offs = set()                            # every block this domain freed (a freed slot may be reused at once)

    def _st(self, o, v): ctypes.c_int32.from_address(self.S.W.base + self.state + o).value = v
    @property
    def epoch(self): return self.S.ld(self.state + 8)

    def new_owner(self, permanent=False):
        o = self.next_owner; self.next_owner += 1
        if permanent: self.permanent.add(o)
        return o

    # ── reference counts ────────────────────────────────────────────────────────────────────────────────────
    def cnt(self, b): return self.counts.get(b, 1)

    def edges(self, b):
        """the blocks b references: a map's root node (and a record's type box), a node's children, key and value
        blocks, a struct's ref fields, an atom block's current value"""
        S = self.S
        if b < 65536: return []
        if S.is_map(b):
            out = [c for c in [S.map_child(b)] if c]
            meta = S.ld(b + 524)
            if meta >= 65536 and S.ld(meta) == RTYP: out.append(meta)
            return out
        if S.ld(b) == NODE_LO and S.u8(b + 256) == TAG_BITMAP:
            kids, ents = S.node_parts(b)
            out = list(kids)
            for kb, vt in ents:
                kblk = S.key_block(kb)
                if kblk: out.append(kblk)
                if vt and vt >= 65536: out.append(vt)
            return out
        if S.ld(b) == RTYP:
            v = S.ld(b + 24); return [v] if v >= 65536 else []
        if S.is_struct(b):
            sh = S.ld(b + 260); k = S.t[0].K; out = []
            for i in range(k["shape_count"](sh)):
                if k["shape_field_type"](sh, i) == 4:
                    v = S.ld(b + 264 + k["shape_field_off"](sh, i) - 8 + 16)
                    if v >= 65536: out.append(v)
            return out
        if S.ld(b) == ATOM_LO and S.ld(b + 4) == ATOM_LO:
            v = S.t[0].pr("rt-atom-peek")(b); return [v] if v and v >= 65536 else []
        return []

    def publish(self, root):
        """a new root is referenced by an atom's slot: every block this commit created (not yet counted) counts its
        references — a target counted before gains one, a target created here holds as many as it has new parents"""
        if root is None or root < 65536: return
        incs, new, work = collections.Counter(), set(), [root]
        incs[root] += 1
        while work:
            b = work.pop()
            if b < 65536 or b in self.published or b in new: continue
            new.add(b)
            for t in self.edges(b):
                incs[t] += 1
                if t not in self.published and t not in new: work.append(t)
        for t, k in incs.items():
            if t in new:
                if k > 1: self.counts[t] = k
            else:
                self.counts[t] = self.cnt(t) + k; self.stats["count incs"] += k
        self.published |= new

    def freeable(self, b):
        o = self.resolve(self.S.owner(b))
        return o // 256 == self.did and o not in self.permanent and o != self.did * 256

    def release(self, b, frees):
        """one reference to b is gone: a block whose count reaches zero is freed, and its own references go with it;
        a block still referenced elsewhere stops the walk"""
        if self.deferred:
            # DEFERRED RELEASE: a block at zero is queued with an entry of 0 (retiring) and NOT descended; a store that
            # meets it before its epoch is safe takes it back (0 -> 1). The flush re-reads the count, frees only a block
            # still at 0, and only then releases its references (gaps.py G1)
            c = self.cnt(b) - 1
            if c > 0:
                if c == 1: self.counts.pop(b, None)
                else: self.counts[b] = c
                self.stats["count decs"] += 1
            elif b is not None and b >= 65536:
                self.counts[b] = 0; frees.add(b)
            return
        work = [b]
        while work:
            x = work.pop()
            if x is None or x < 65536: continue
            c = self.cnt(x) - 1
            if c > 0:
                if c == 1: self.counts.pop(x, None)
                else: self.counts[x] = c
                self.stats["count decs"] += 1
                continue
            self.counts.pop(x, None)
            if not self.freeable(x):
                self.published.discard(x); continue
            frees.add(x); self.published.discard(x)
            work.extend(self.edges(x))

    def resolve(self, o):
        while o in self.forward: o = self.forward[o]
        return o

    def domain_of(self, v):
        return self.resolve(self.S.owner(v)) // 256

    # ── reader pins (slab words in the state block) ─────────────────────────────────────────────────────────
    def pin(self, slot):
        self._st(16 + 4 * slot, self.epoch); return slot
    def unpin(self, slot):
        self._st(16 + 4 * slot, 0)
    def min_pinned(self):
        ps = [self.S.ld(self.state + 16 + 4 * i) for i in range(self.NPINS)]
        ps = [p for p in ps if p]
        return min(ps) if ps else None

    def flush(self):
        """free every queued entry whose epoch no pin can still see (eve: epoch < the safe epoch)"""
        if self.counting and self.deferred:
            return self.flush_deferred()
        safe = self.min_pinned()
        keep = []
        for ep, offs in self.queue:
            if safe is None or ep < safe:
                for b in offs:
                    if self.S.is_free(b):
                        self.stats["double-free refused"] += 1
                        continue
                    # freed AS ITS PAGE'S OWNER: a free from another allocator id goes to the owner's remote queue and
                    # stays allocated until that owner drains it
                    self.S.set_owner(self.S.owner(b))
                    self.S.t[0].K["free_block_off"](b); self.stats["freed"] += 1; self.freed_offs.add(b)
                self.S.set_owner(self.did * 256)
            else:
                keep.append((ep, offs))
        self.queue = keep

    def flush_deferred(self):
        """the deferred release's flush: a safe entry's block is freed only if its count is still 0 (a store may have
        taken it back); its references are released then, and a reference that reaches 0 is queued at the CURRENT epoch
        (a reader that reached it through another holder may still be pinned)"""
        while True:
            safe = self.min_pinned()
            keep, nxt = [], set()
            for ep, offs in self.queue:
                if safe is not None and ep >= safe:
                    keep.append((ep, offs)); continue
                for b in offs:
                    if self.counts.get(b, 1) != 0:
                        self.stats["taken back"] += 1; continue
                    del self.counts[b]; self.published.discard(b)
                    if not self.freeable(b): continue
                    if self.S.is_free(b):
                        self.stats["double-free refused"] += 1; continue
                    kids = self.edges(b)
                    self.S.set_owner(self.S.owner(b))
                    self.S.t[0].K["free_block_off"](b); self.stats["freed"] += 1; self.freed_offs.add(b)
                    self.S.set_owner(self.did * 256)
                    for t in kids:
                        c = self.cnt(t) - 1; self.stats["count decs"] += 1
                        if c > 0:
                            if c == 1: self.counts.pop(t, None)
                            else: self.counts[t] = c
                        else:
                            self.counts[t] = 0; nxt.add(t)
            self.queue = keep
            if not nxt: return
            self.retire(nxt)

    def retire(self, offs):
        self.queue.append((self.epoch, sorted(offs)))
        self._st(8, self.epoch + 1)                         # every committed write advances the domain epoch

    # ── slot atoms and swap! ────────────────────────────────────────────────────────────────────────────────
    def atom(self, init_builder=None, owner=None):
        a = SlotAtom(self, owner or self.new_owner(), init_builder)
        self.slots.append(a); self._st(12, len(self.slots))
        if self.counting:
            self.publish(a.peek())                         # the atom's slot references its first value
            self.published.add(a.a)                        # the domain's slot table references the atom block
        return a

    def swap(self, a, f, pin_slot=0, adopt=False):
        S = self.S
        self.pin(pin_slot)
        try:
            S.set_owner(a.owner)
            old = a.peek()
            new = f(old)
            if new != old and new >= 65536 and self.domain_of(new) != self.did:
                self.stats["foreign refused"] += 1
                raise ForeignDomainValue("swap!: value allocated in atom domain %d (%s); the atom is in domain %d (%s)"
                                         % (self.domain_of(new), "foreign", self.did, self.name))
            r = S.t[0].P["kcas"](a.a, old, new)
            if S.ld(r + 16) != 1:
                raise RuntimeError("spike: lost CAS (single writer)")
            if self.counting:
                frees = set()
                self.publish(new)
                self.release(old, frees)
                self.retire(frees)
                self.stats["writes"] += 1
                return new
            out = S.diff(old, new)
            if self.share_rule:
                if not adopt and S.is_map(new):            # a reference another owner holds, stored here: shared
                    oe = S.map_entries(old) if S.is_map(old) else {}
                    for kb, v in S.map_entries(new).items():
                        if v and v >= 65536 and oe.get(kb) != v and self.resolve(S.owner(v)) != a.owner:
                            self.shared.add(v); self.stats["shared marks"] += 1
                for root in self.shared & out:            # a shared root and everything under it stay
                    out -= S.reach(root)
            mine = {b for b in out if self.resolve(S.owner(b)) == a.owner}
            self.retire(mine)
            self.stats["writes"] += 1
            return new
        finally:
            self.unpin(pin_slot)
            S.set_owner(self.did * 256)
            self.flush()


class SlotAtom:
    def __init__(self, D, owner, init_builder):
        self.D, self.owner = D, owner
        S = D.S
        S.set_owner(owner)
        v = init_builder() if init_builder else S.map0()
        self.a = S.t[0].pr("rt-atom-new")(v)
        S.set_owner(D.did * 256)
    def peek(self, th=None): return (th or self.D.S.t[0]).pr("rt-atom-peek")(self.a)


class Scope:
    """a form scope: a slot atom of the runtime domain whose state is its temporaries"""
    def __init__(self, D, parent):
        self.D, self.parent = D, parent                    # parent: the adopter (a SlotAtom: a frame or a long-lived atom)
        self.atom = D.atom()
        self.adopted = set()
        Scope.n = getattr(Scope, "n", 0) + 1
        self.pin_slot = 1 + Scope.n % (Domain.NPINS - 1)   # the scope's reader pin, held open .. toss
        self.made = []                                     # atoms this scope made: their slot holds end with it
        D.pin(self.pin_slot)
    def make_atom(self, builder):
        a = self.D.atom(builder, owner=self.atom.owner); self.made.append(a); return a
    def put(self, key, builder):
        S = self.D.S
        return self.D.swap(self.atom, lambda old: S.passoc(old, S.box(key), builder()))
    def get(self, key): return self.D.S.get(self.atom.peek(), key)
    def promote(self, key, target, tkey):
        """ADOPTION: the target stores the scope's reference — no copy"""
        S = self.D.S
        ref = self.get(key)
        self.D.swap(target, lambda old: S.passoc(old, S.box(tkey), ref), adopt=True)
        self.adopted.add(key)
        return ref
    def toss(self):
        """the scope's end: a write to just its adopted entries (the write-time diff reclaims the leftovers under the
        domain epoch), then the scope's own root and nodes retire shallowly and its owner is forwarded to the adopter"""
        D, S = self.D, self.D.S
        keep = list(self.adopted)
        def to_adopted(old):
            m = S.map0()
            for k in keep: m = S.passoc(m, S.box(k), S.get(old, k))
            return m
        final = D.swap(self.atom, to_adopted)
        if D.counting:
            frees = set()
            D.release(self.atom.a, frees)                  # the slot table lets go of the scope atom: its value goes
            for a in self.made: D.release(a.a, frees)      # and of every atom the scope made (an adopted one stays)
            D.retire(frees); D.unpin(self.pin_slot); D.flush()
            return
        shallow = {final}
        def nodes(n):
            if n == 0: return
            shallow.add(n)
            for c in S.node_parts(n)[0]: nodes(c)
        nodes(S.map_child(final))
        D.forward[self.atom.owner] = self.parent.owner
        D.retire({b for b in shallow if not S.is_free(b)} | {self.atom.a})
        D.unpin(self.pin_slot)
        D.flush()


# ═══ the tests ═══════════════════════════════════════════════════════════════════════════════════════════════
def build_map(S, n, base):
    m = S.map0()
    for i in range(n): m = S.passoc(m, S.box(i), S.fresh_box(base + i))
    return m

def map_whole(S, m, n, base, th=None):
    if S.count(m, th) != n: return False
    for i in (0, n // 2, n - 1):
        v = S.get(m, i)
        if v is None or v < 65536 or S.ld(v + 16) != base + i: return False
    return True

def churn(S, owner, n=3000):
    S.set_owner(owner)
    for i in range(n): S.fresh_box(900000 + i)

RESULTS = []
def result(name, ok, detail):
    RESULTS.append((name, ok)); print("RESULT %-34s %s  %s" % (name, "PASS" if ok else "FAIL", detail), flush=True)

def t_zero_copy(S):
    """T1: promotion is adoption — the adopter stores the very blocks the scope built; what it allocates is its own
    path copy, independent of the result's size. Contrast: the same promotion by copy (a rebuild under the adopter)."""
    D = Domain(S, 1, "runtime"); parent = D.atom()
    rows = []
    for n in (1000, 10000, 30000):
        sc = Scope(D, parent)
        sc.put(1, lambda: build_map(S, n, 0))
        R = sc.get(1); rreach = S.reach(R)
        before = S.reach(parent.peek())
        sc.promote(1, parent, 100 + n % 97)
        after = S.reach(parent.peek())
        adopted_same = S.get(parent.peek(), 100 + n % 97) == R
        new_blocks = len(after - before - rreach)
        copy_blocks = len(rreach)                          # a copy-promotion allocates at least every block the result reaches
        rows.append((n, adopted_same, new_blocks, len(rreach), copy_blocks))
        sc.toss()
    ok = all(r[1] for r in rows) and max(r[2] for r in rows) <= 8
    result("T1 zero-copy promotion", ok, " | ".join("N=%d adopter holds the scope's own blocks: %s; blocks the adoption allocated: %d (the result reaches %d; a copy would allocate >= %d)" % r for r in rows))

def t_toss_reclaims(S):
    """T2: the toss reclaims every leftover through the write-time diff under the domain epoch; the adopted result
    survives, whole, past a churn of the freed slots."""
    D = Domain(S, 2, "runtime"); parent = D.atom()
    sc = Scope(D, parent)
    sc.put(1, lambda: build_map(S, 2000, 0))        # the result
    temps = []
    for k in range(2, 7):                                  # five temporaries, each rewritten three times (path copies)
        sc.put(k, lambda k=k: build_map(S, 300, k * 1000))
        for j in range(3):
            sc.put(k, lambda k=k, j=j: S.passoc(sc.get(k), S.box(j), S.fresh_box(77)))
        temps.append(sc.get(k))
    R = sc.get(1)
    temp_blocks = set().union(*[S.reach(t) for t in temps]) - S.reach(R)
    sc.promote(1, parent, 7)
    sc.toss()
    D.flush()
    still = [b for b in temp_blocks if not S.is_free(b)]
    churn(S, parent.owner)
    whole = map_whole(S, S.get(parent.peek(), 7), 2000, 0)
    ok = not still and whole and D.stats["double-free refused"] == 0
    result("T2 toss reclaims leftovers", ok, "leftover blocks %d, still allocated after the toss %d; result whole after churn %s; freed %d; double-free refused %d"
           % (len(temp_blocks), len(still), whole, D.stats["freed"], D.stats["double-free refused"]))

def t_foreign(S):
    """T3: swap! refuses a value another domain allocated — loudly — and the atom keeps its value"""
    RT = Domain(S, 3, "runtime"); FD = Domain(S, 4, "foreign")
    a = RT.atom(lambda: build_map(S, 10, 0)); before = a.peek()
    S.set_owner(FD.new_owner()); foreign_val = build_map(S, 10, 500); S.set_owner(RT.did * 256)
    try:
        RT.swap(a, lambda old: foreign_val)
        raised = None
    except ForeignDomainValue as e:
        raised = str(e)
    ok = raised is not None and a.peek() == before and map_whole(S, a.peek(), 10, 0)
    result("T3 foreign value refused", ok, "raised: %s; atom unchanged %s" % (raised, a.peek() == before))

def t_uaf_classes(S):
    """T4: the work's use-after-free classes, rebuilt as atom-domain shapes; none may reproduce"""
    D = Domain(S, 5, "runtime"); frame = D.atom()
    cache_owner = D.new_owner(permanent=True)
    # ML-1a: a cached box (the cache's owner minted it) used as a scope temporary, the scope tossed
    S.set_owner(cache_owner); cached = S.box(3007); S.set_owner(D.did * 256)
    sc = Scope(D, frame); sc.put(1, lambda: S.passoc(S.map0(), S.box(2), cached)); sc.toss(); D.flush(); churn(S, frame.owner)
    r1 = (not S.is_free(cached)) and S.box(3007) == cached and S.ld(cached + 16) == 3007
    # ML-1b: an intern-table insert made while a scope runs. THE RULE: a permanent table's insert allocates under the
    # TABLE's owner (what unit_journal_hold does today) — then used as a scope temporary and the scope tossed. The
    # control makes the same insert under the SCOPE's owner: the toss retires it, and the table answers a freed leaf.
    table_owner = D.new_owner(permanent=True)
    def intern_under(owner, text):
        S.set_owner(owner)
        buf = S.t[0].K["alloc_block"](6); ctypes.memmove(S.W.base + buf, text, len(text))
        leaf = S.t[0].K["string_intern"](buf, len(text))
        return leaf, buf
    sc = Scope(D, frame)
    leaf, buf = intern_under(table_owner, b"spike/interned-under-the-table-owner")
    sc.put(1, lambda: S.passoc(S.map0(), S.box(2), leaf)); sc.toss(); D.flush(); churn(S, frame.owner)
    again, _ = intern_under(frame.owner, b"spike/interned-under-the-table-owner")
    r1b = again == leaf and not S.is_free(leaf)
    sc = Scope(D, frame)
    cleaf, _ = intern_under(sc.atom.owner, b"spike/interned-under-the-scope-owner")
    sc.put(1, lambda: S.passoc(S.map0(), S.box(2), cleaf)); sc.toss(); D.flush(); churn(S, frame.owner)
    control_freed = S.is_free(cleaf) or S.ld(cleaf) != S.ld(leaf)
    S.set_owner(D.did * 256)
    # ML-9: a form's local across a task scope (the form's value is in no atom: a local); the task tossed
    S.set_owner(frame.owner); local = build_map(S, 64, 500000); S.set_owner(D.did * 256)
    task = Scope(D, frame)
    task.put(1, lambda: build_map(S, 200, 7000)); task.put(2, lambda: S.fresh_box(5))
    task.toss(); D.flush(); churn(S, frame.owner)
    r9 = map_whole(S, local, 64, 500000)
    # ML-10: the mapwrites shape — an atom's map written in 120 scopes, temporaries hand-freed and reused meanwhile
    a = D.atom(lambda: build_map(S, 200, 0)); r10 = True
    for u in range(1, 121):
        sc = Scope(D, frame)
        for i in range(50):
            D.swap(a, lambda old, u=u, i=i: S.passoc(old, S.box((u * 50 + i) % 200), S.fresh_box(100000 + u * 50 + i)))
        sc.put(1, lambda: build_map(S, 20, u)); sc.toss()
        if S.count(a.peek()) != 200: r10 = False; break
    # ML-11: slab structs (deftype instances) whose ref fields hold the scope's boxes, as scope temporaries; the
    # shape is a registry row under the table owner
    K = S.t[0].K
    S.set_owner(table_owner)
    sig = b"x:4|y:4"; sb = K["alloc_block"](6); ctypes.memmove(S.W.base + sb, sig, len(sig))
    kx = K["alloc_block"](6); ctypes.memmove(S.W.base + kx, b"xy", 2)
    kt = K["alloc_block"](6)
    for i, (o, l) in enumerate([(kx, 1), (kx + 1, 1)]):
        ctypes.c_int32.from_address(S.W.base + kt + 8 * i).value = o
        ctypes.c_int32.from_address(S.W.base + kt + 8 * i + 4).value = l
    tt = K["alloc_block"](6)
    for i in range(2): ctypes.c_int32.from_address(S.W.base + tt + 4 * i).value = 4
    shape = K["shape_register"](sb, len(sig), 2, kt, tt)
    sc = Scope(D, frame)
    def mk_struct(i):
        st = K["struct_alloc"](shape, 0)   # [shape flags] since c-speed U2.1 K6a
        K["struct_put"](st, 0, S.fresh_box(10 * i)); K["struct_put"](st, 1, S.fresh_box(10 * i + 1))
        return st
    for i in range(1, 6):
        sc.put(i, lambda i=i: mk_struct(i))
    tb = {b for b in S.reach(sc.atom.peek()) if S.owner(b) == sc.atom.owner}
    structs_seen = sum(1 for b in tb if S.is_struct(b))
    sc.toss(); D.flush()
    r11 = structs_seen == 5 and all(S.is_free(b) for b in tb) and not S.is_free(shape)
    ok = r1 and r1b and r9 and r10 and r11 and D.stats["double-free refused"] == 0
    result("T4 the use-after-free classes", ok, "ML-1a cached box intact %s | ML-1b table-owned insert intact %s (control: a scope-owned insert retired by the toss: %s) | ML-9 form local whole %s | ML-10 120 scopes, map whole %s | ML-11 5 structs + ref fields reclaimed, shape intact %s | double-free refused %d"
           % (r1, r1b, control_freed, r9, r10, r11, D.stats["double-free refused"]))

def t_share(S):
    """T5 (the operator's sharing rule): two runtime atoms share M by reference, no `$`; the owner drops M.
    arm a — the write-time diff alone; arm b — the candidate SHARE RULE (a reference another atom owns, stored by a
    plain swap, is marked shared: O(1) a reference, a side set; the owner's write skips a shared root)."""
    rows = []
    for rule in (False, True):
        D = Domain(S, 6 + rule, "runtime"); D.share_rule = rule; D.counting = False
        a = D.atom(); b = D.atom()
        D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 100, 300)))
        M = S.get(a.peek(), 1); mb = S.reach(M)
        D.swap(b, lambda old: S.passoc(old, S.box(1), M))
        D.swap(a, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))
        D.flush(); churn(S, a.owner); churn(S, b.owner)
        whole = map_whole(S, S.get(b.peek(), 1), 100, 300)
        D.swap(b, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))   # now b drops it too
        D.flush()
        leaked = sum(1 for x in mb if x not in D.freed_offs)       # never freed (a freed slot can be reused at once)
        rows.append((rule, whole, leaked, len(mb)))
    # arm c — REFERENCE COUNTS (the operator's "used by how many"): b stores a's M, then BOTH write inside the shared
    # subtree (b: key 5 replaced, key 100 added; a: key 7 replaced), a drops its M'', and b's M' must read whole with
    # b's own write; then b drops it, and every block of M, M' and M'' must be free.
    D = Domain(S, 8, "runtime"); D.counting = True
    a = D.atom(); b = D.atom()
    D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 100, 300)))
    M = S.get(a.peek(), 1)
    D.swap(b, lambda old: S.passoc(old, S.box(1), M))
    shared_count = D.cnt(M)
    def inside(old, edits):
        m = S.get(old, 1)
        for k, v in edits: m = S.passoc(m, S.box(k), S.fresh_box(v))
        return S.passoc(old, S.box(1), m)
    D.swap(b, lambda old: inside(old, [(5, 9005), (100, 400)]))
    D.swap(a, lambda old: inside(old, [(7, 8007)]))
    Mb, Ma = S.get(b.peek(), 1), S.get(a.peek(), 1)
    every = S.reach(M) | S.reach(Mb) | S.reach(Ma)
    a_view = map_whole(S, Ma, 100, 300) and S.ld(S.get(Ma, 7) + 16) == 8007 and S.ld(S.get(Ma, 5) + 16) == 305
    D.swap(a, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))     # a drops its copy
    D.flush(); churn(S, a.owner); churn(S, b.owner)
    Mb = S.get(b.peek(), 1)
    b_whole = (map_whole(S, Mb, 101, 300) and S.ld(S.get(Mb, 5) + 16) == 9005 and S.ld(S.get(Mb, 7) + 16) == 307
               and not any(S.is_free(x) for x in S.reach(Mb)))
    freed_by_a = sum(1 for x in every if x in D.freed_offs)
    D.swap(b, lambda old: S.t[0].pr("rt-map-dissoc")(old, S.box(1)))     # now b drops it too
    D.flush()
    leaked_c = sum(1 for x in every if x not in D.freed_offs)
    ok = a_view and b_whole and leaked_c == 0 and D.stats["double-free refused"] == 0
    result("T5 cross-atom share", ok, " | ".join("%s: b's map whole after a dropped it %s; after both dropped it, %d of %d blocks still allocated"
                                                  % ("share rule" if r else "diff alone", w, l, n) for r, w, l, n in rows)
           + " | REFERENCE COUNTS: M's count once b stored it %d; both wrote inside it (a's view intact %s); after a dropped its copy, b's map whole with b's write %s (%d of the %d blocks freed by a's drop); after b dropped it, %d of %d still allocated; count incs %d, decs %d; double frees %d"
           % (shared_count, a_view, b_whole, freed_by_a, len(every), leaked_c, len(every), D.stats["count incs"], D.stats["count decs"], D.stats["double-free refused"]))

def t_deref_pin(S):
    """T7 (the operator's deref rule): a scope reads an atom's value with no `$` and holds it; the atom replaces it;
    the scope's epoch pin keeps it whole until the scope's toss, which frees it"""
    D = Domain(S, 9, "runtime"); frame = D.atom()
    a = D.atom(); D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 200, 800)))
    sc = Scope(D, frame)
    held = S.get(a.peek(), 1); hb = S.reach(held)             # the deref: a reference into the runtime, no copy
    D.swap(a, lambda old: S.passoc(old, S.box(1), build_map(S, 5, 0)))   # the atom replaces it: queued under the pin
    churn(S, frame.owner)
    during = map_whole(S, held, 200, 800) and not any(S.is_free(x) for x in hb)
    sc.toss(); D.flush()
    after = all(S.is_free(x) for x in hb if S.owner(x) == a.owner)
    result("T7 deref held across the source's write", during and after, "held value whole until the scope's toss %s; freed at the toss %s" % (during, after))

def t_reader(S):
    """T6: a reader on ANOTHER THREAD (a second instance over the same memory) pins the domain epoch and holds a
    scope temporary; the toss queues it; it is freed only after the reader unpins"""
    D = Domain(S, 7, "runtime"); frame = D.atom()
    sc = Scope(D, frame)
    sc.put(1, lambda: build_map(S, 300, 4000))
    t1 = S.t[1]
    D.pin(3)                                                 # thread 1's pin, slot 3
    held = S.get(t1.pr("rt-atom-peek")(sc.atom.a), 1)        # thread 1's own instance reads the scope's state
    hb = S.reach(held)
    sc.toss(); D.flush(); churn(S, frame.owner)
    during = map_whole(S, held, 300, 4000, t1) and not any(S.is_free(b) for b in hb)
    D.unpin(3); D.flush()
    after = all(S.is_free(b) for b in hb if S.owner(b) == sc.atom.owner)
    result("T6 cross-thread reader pin", during and after, "held value whole while pinned %s; freed after unpin %s" % (during, after))

def t_scope_atoms(S):
    """T8 (ML-12's shape, d_atom_fresh): atoms a scope creates are its own — they allocate under the scope's owner — and
    dropping them at the toss reclaims each atom and its whole current value; one promoted atom survives, whole"""
    D = Domain(S, 10, "runtime"); frame = D.atom()
    sc = Scope(D, frame)
    made = []
    for i in range(20):
        a = sc.make_atom(lambda i=i: build_map(S, 30, 1000 * i))
        for j in range(5):
            D.swap(a, lambda old, j=j: S.passoc(old, S.box(j), S.fresh_box(7000 + j)))
        sc.put(100 + i, lambda a=a: a.a)                        # the atom handle is a scope temporary
        made.append(a)
    blocks = set()
    for a in made[1:]: blocks |= S.reach(a.a)
    keep = made[0]; kb = S.reach(keep.a)
    sc.promote(100, frame, 1)                                   # one atom handle adopted by the frame
    sc.toss(); D.flush(); churn(S, frame.owner)
    still = [b for b in blocks - kb if not S.is_free(b)]
    kv = keep.peek()
    whole = S.count(kv) == 30 and S.ld(S.get(kv, 29) + 16) == 29 and S.ld(S.get(kv, 0) + 16) == 7000
    ok = not still and whole and D.stats["double-free refused"] == 0
    result("T8 atoms a scope creates", ok, "19 dropped atoms: %d of %d blocks still allocated after the toss; the adopted atom's value whole %s; double frees %d"
           % (len(still), len(blocks - kb), whole, D.stats["double-free refused"]))

def t_count_cost(S):
    """T9: on an atom nothing shares, reference counts free exactly what the write-time diff frees, write by write;
    their cost per write, and the count table's size (an entry only where a block has more than one holder)"""
    import random
    rows = []
    for counting in (False, True):
        D = Domain(S, 11 + counting, "runtime"); D.counting = counting
        a = D.atom(lambda: build_map(S, 10000, 0))
        D.flush()
        f0, i0, d0 = D.stats["freed"], D.stats["count incs"], D.stats["count decs"]
        rnd, freed_per = random.Random(7), []
        for w in range(200):
            k = rnd.randrange(10000); before = D.stats["freed"]
            D.swap(a, lambda old, k=k, w=w: S.passoc(old, S.box(k), S.fresh_box(20000 + w)))
            freed_per.append(D.stats["freed"] - before)
        whole = S.count(a.peek()) == 10000 and S.ld(S.get(a.peek(), 5000) + 16) in (5000,) + tuple(range(20000, 20200))
        rows.append(dict(counting=counting, freed=D.stats["freed"] - f0, per=freed_per, incs=D.stats["count incs"] - i0,
                         decs=D.stats["count decs"] - d0, entries=len(D.counts), whole=whole))
    same = rows[0]["per"] == rows[1]["per"]
    ok = same and all(r["whole"] for r in rows) and rows[1]["entries"] == 0
    c = rows[1]
    result("T9 counts on an unshared atom", ok, "200 writes into a 10,000-entry map: blocks freed by the write-time diff %d, by counts %d (write by write identical: %s); counts' cost: %.1f incs and %.1f decs a write; count-table entries after: %d; the map whole in both %s"
           % (rows[0]["freed"], c["freed"], same, c["incs"] / 200, c["decs"] / 200, c["entries"], all(r["whole"] for r in rows)))

TESTS_ALL = [t_zero_copy, t_toss_reclaims, t_foreign, t_uaf_classes, t_share, t_reader, t_deref_pin, t_scope_atoms,
             t_count_cost]

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", default=KERNEL)
    ap.add_argument("--pr", default=PROGRAM_RUNTIME)
    ap.add_argument("--counting", action="store_true", help="every domain frees by reference counts (the sharing design)")
    ap.add_argument("--deferred-release", action="store_true", help="with --counting: a block at zero is queued, re-checked and released at the flush")
    ap.add_argument("tests", nargs="*")
    a = ap.parse_args()
    COUNTING = a.counting
    DEFERRED = a.deferred_release
    sel = [f for f in TESTS_ALL if not a.tests or any(f.__name__.endswith(n) for n in a.tests)]
    for f in sel:
        S = Slab(a.kernel, a.pr)                            # a fresh slab per test
        try:
            f(S)
        except Exception as e:
            result(f.__name__, False, "EXCEPTION %s: %s" % (type(e).__name__, e))
    print("SPIKE: %d/%d PASS" % (sum(1 for _, ok in RESULTS if ok), len(RESULTS)))
