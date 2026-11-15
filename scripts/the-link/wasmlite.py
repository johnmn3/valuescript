#!/usr/bin/env python3
# wasmlite.py — a reader of the modules THE LINK links over and makes (the template cut, a generation, a record's module),
# for dropdel.py. Its instruction walk is boot.wat's own `$lk_rewrite`, so it covers exactly the set THE LINK carries
# (MVP, sign-ext, bulk memory, atomics, exceptions legacy + try_table, tail calls, ref.func); a body it cannot walk to its
# closing `end` is reported, never guessed. `arms()` reads a `CALL/utility.call-by-name-<n>` trampoline ($lk_trampfill's layout),
# `buckets()` the content-bucketed layout a pair link writes since L-SLOWCOMPILE ($lk_bkbody: shadowing is per bucket), and
# `call_graph(discount=True)` leaves out the arms that can never run (shadowed — see `live_arms`). A trampoline in
# neither layout is read whole (every call in it live). No JavaScript.
from collections import deque

def uleb(b, p):
    r = 0; s = 0
    while True:
        c = b[p]; p += 1; r |= (c & 0x7f) << s; s += 7
        if c < 0x80: return r, p

def sleb(b, p):
    r = 0; s = 0
    while True:
        c = b[p]; p += 1; r |= (c & 0x7f) << s; s += 7
        if c < 0x80:
            if c & 0x40: r -= 1 << s
            return r, p

def skip(b, p):
    while b[p] & 0x80: p += 1
    return p + 1

def enc_u(v):
    o = bytearray()
    while True:
        c = v & 0x7f; v >>= 7
        if v: o.append(c | 0x80)
        else: o.append(c); return bytes(o)

def _limits(b, p):
    fl = b[p]; p += 1; _, p = uleb(b, p)
    if fl & 1: _, p = uleb(b, p)
    return p

class Module:
    def __init__(self, data):
        self.b = b = bytes(data)
        if b[:4] != b'\0asm' or b[4:8] != b'\1\0\0\0': raise ValueError('not a wasm module')
        self.secs = []                                   # (id, content start, content end, header start)
        p = 8
        while p < len(b):
            h = p; sid = b[p]; sz, q = uleb(b, p + 1); self.secs.append((sid, q, q + sz, h)); p = q + sz
        if p != len(b): raise ValueError('section sizes overrun the module')
        self.customs = {}                                # name -> (payload start, end, section index): the LAST of a
        for i, (sid, s, e, h) in enumerate(self.secs):   # name, as $lk_tparse keeps it (each one overwrites the slot)
            if sid == 0:
                nl, q = uleb(b, s); self.customs[b[q:q + nl].decode('utf-8', 'replace')] = (q + nl, e, i)
        self.types = []                                  # functype bytes (60 · params · results) per type index
        s = self.sec(1)
        if s:
            n, p = uleb(b, s[0])
            for _ in range(n):
                if b[p] != 0x60: raise ValueError(f'type form {b[p]:#x} not handled')
                q = p + 1; k, q = uleb(b, q); q += k; k, q = uleb(b, q); q += k
                self.types.append(b[p:q]); p = q
        self.nimp = 0; self.ftypes = []
        s = self.sec(2)
        if s:
            n, p = uleb(b, s[0])
            for _ in range(n):
                l, p = uleb(b, p); p += l; l, p = uleb(b, p); p += l
                k = b[p]; p += 1
                if k == 0: t, p = uleb(b, p); self.ftypes.append(t); self.nimp += 1
                elif k == 1: p = _limits(b, p + 1)       # table: reftype · limits
                elif k == 2: p = _limits(b, p)           # memory: limits
                elif k == 3: p += 2                      # global: valtype · mut
                elif k == 4: p += 1; _, p = uleb(b, p)   # tag: attribute · typeidx
                else: raise ValueError(f'import kind {k} not handled')
        self.ndef = 0
        s = self.sec(3)
        if s:
            n, p = uleb(b, s[0]); self.ndef = n
            for _ in range(n): t, p = uleb(b, p); self.ftypes.append(t)
        self.exports = []                                # (name, kind, index, entry start, entry end)
        s = self.sec(7)
        if s:
            n, p = uleb(b, s[0])
            for _ in range(n):
                st = p; l, p = uleb(b, p); nm = b[p:p + l].decode('utf-8', 'replace'); p += l; k = b[p]; p += 1
                x, p = uleb(b, p); self.exports.append((nm, k, x, st, p))
        self.start = None
        s = self.sec(8)
        if s: self.start, _ = uleb(b, s[0])
        self.bodies = []                                 # (entry start, body start, body end) per defined function
        s = self.sec(10)
        if s:
            n, p = uleb(b, s[0])
            for _ in range(n):
                st = p; sz, q = uleb(b, p); self.bodies.append((st, q, q + sz)); p = q + sz
        if len(self.bodies) != self.ndef: raise ValueError(f'{len(self.bodies)} bodies for {self.ndef} functions')
        self.elem_funcs = self._elems(); self.global_funcs = self._globals()

    def sec(self, sid):
        for i, s, e, h in self.secs:
            if i == sid: return (s, e)
        return None

    def body(self, f):
        st, s, e = self.bodies[f - self.nimp]; return self.b[s:e]

    def func_exports(self):
        out = {}
        for nm, k, x, _, _ in self.exports:
            if k == 0: out.setdefault(x, []).append(nm)
        return out

    def _expr_funcs(self, p):
        b = self.b; out = []
        while True:
            op = b[p]; p += 1
            if op == 0x0b: return out, p
            if op == 0xd2: x, p = uleb(b, p); out.append(x)
            elif op in (0x41, 0x42, 0x23): p = skip(b, p)
            elif op == 0x43: p += 4
            elif op == 0x44: p += 8
            elif op == 0xd0: p += 1
            else: raise ValueError(f'const-expr opcode {op:#x} not handled')

    def _elems(self):
        s = self.sec(9); out = []
        if not s: return out
        b = self.b; n, p = uleb(b, s[0])
        for _ in range(n):
            fl, p = uleb(b, p)
            if fl in (2, 6): _, p = uleb(b, p)                                   # table index
            if fl in (0, 2, 4, 6): _, p = self._expr_funcs(p)                    # offset
            if fl in (1, 2, 3, 5, 6, 7): p += 1                                  # elemkind / reftype
            m, p = uleb(b, p)
            for _ in range(m):
                if fl < 4: x, p = uleb(b, p); out.append(x)
                else: xs, p = self._expr_funcs(p); out += xs
        return out

    def _globals(self):
        s = self.sec(6); out = []
        if not s: return out
        b = self.b; n, p = uleb(b, s[0])
        for _ in range(n):
            p += 2; xs, p = self._expr_funcs(p); out += xs
        return out

    def func_names(self):
        r = self.customs.get('name'); out = {}
        if not r: return out
        b = self.b; p, e, _ = r
        while p < e:
            sid = b[p]; sz, q = uleb(b, p + 1)
            if sid == 1:
                n, t = uleb(b, q)
                for _ in range(n):
                    i, t = uleb(b, t); l, t = uleb(b, t); out[i] = b[t:t + l].decode('utf-8', 'replace'); t += l
            p = q + sz
        return out

    def _walk(self, p, e):
        """$lk_rewrite's walk of [p, e) -> ([(opcode, funcidx)] of call / return_call / ref.func, reached e exactly)"""
        calls = []
        while p < e:
            s = self._step(p)
            if s is None: return calls, False
            _, p, c = s
            if c: calls.append(c)
        return calls, p == e

    def _step(self, p):
        """one instruction of $lk_rewrite's walk at p -> (opcode, the offset after it, (opcode, funcidx) of a call /
        return_call / ref.func or None); None at an opcode the walk does not carry"""
        b = self.b; c = None
        op = b[p]; p += 1
        if op in (0x02, 0x03, 0x04, 0x06, 0x1f):                          # block loop if try try_table: blocktype
            x = b[p]
            if x == 0x40 or 0x6f <= x <= 0x7f: p += 1
            else: _, p = sleb(b, p)
            if op == 0x1f:
                m, p = uleb(b, p)
                for _ in range(m):
                    kk = b[p]; p = skip(b, p + 1)
                    if kk < 2: p = skip(b, p)
        elif op in (0x10, 0x12, 0xd2):
            x, p = uleb(b, p); c = (op, x)
        elif op in (0x11, 0x13): p = skip(b, skip(b, p))
        elif op in (0x0c, 0x0d, 0x07, 0x18, 0x08, 0x09) or 0x20 <= op <= 0x26: p = skip(b, p)
        elif op in (0x3f, 0x40, 0xd0): p += 1
        elif 0x28 <= op <= 0x3e: p = skip(b, skip(b, p))
        elif op in (0x41, 0x42): p = skip(b, p)
        elif op == 0x43: p += 4
        elif op == 0x44: p += 8
        elif op == 0x0e:
            m, p = uleb(b, p)
            for _ in range(m + 1): p = skip(b, p)
        elif op == 0x1c: m, p = uleb(b, p); p += m
        elif op == 0xfc:
            sub, p = uleb(b, p)
            if sub <= 7: pass
            elif sub == 10: p += 2
            elif sub == 11: p += 1
            elif sub == 8: p = skip(b, p) + 1
            elif sub in (9, 13): p = skip(b, p)
            elif sub in (12, 14): p = skip(b, skip(b, p))
            elif 15 <= sub <= 17: p = skip(b, p)
            else: return None
        elif op == 0xfe:
            sub, p = uleb(b, p)
            p = p + 1 if sub == 3 else skip(b, skip(b, p))
        elif op <= 0x01 or op in (0x05, 0x0b, 0x0f, 0x1a, 0x1b, 0xd1, 0x0a, 0x19) or 0x45 <= op <= 0xc4: pass
        else: return None
        return op, p, c

    def _code_start(self, f):
        b = self.b; st, s, e = self.bodies[f - self.nimp]
        n, p = uleb(b, s)
        for _ in range(n): p = skip(b, p) + 1
        return p, e

    def walk(self, f):
        p, e = self._code_start(f); calls, ok = self._walk(p, e)
        return calls, ok and self.b[e - 1] == 0x0b

    def arms(self, f):
        """a trampoline's arms, in order — $lk_armb / $lk_trampfill's shapes, each `local.get 0 · <name> · i32.eq · if`:
        (operand, 'ret', target, calls) calls and returns · (operand, 'throw', None, []) throws the name ((2c)) ·
        (operand, 'remap', C, []) sets local 0 to the canonical twin C and falls through ((2b)). <name> is ('const', k) or
        ('global', g); `calls` are every call in the arm (a rest-packing arm calls f1's rest:new / rest:conj, then the
        target). Returns (arms, the offset where the tail begins) — the tail is the dispatcher call (3) and the `end`."""
        p, e = self._code_start(f); out = []
        while True:
            a = self._arm(p, e, f)
            if a is None: break
            out.append(a[0]); p = a[1]
        return out, p

    def _arm(self, p, e, f):
        """the arm at p, in the shape `arms` reads -> (arm, the offset after it), or None when p starts no arm"""
        b = self.b
        if not (p + 3 < e and b[p] == 0x20 and b[p + 1] == 0x00 and b[p + 2] in (0x41, 0x23)): return None
        q = p + 3
        if b[p + 2] == 0x41: v, q = sleb(b, q); opnd = ('const', v)
        else: v, q = uleb(b, q); opnd = ('global', v)
        if b[q:q + 3] != b'\x46\x04\x40': return None
        q += 3; calls = []; ret = thr = False; remap = None; last41 = None
        while True:
            op = b[q]
            if op == 0x20: _, q = uleb(b, q + 1)
            elif op == 0x21:
                x, q = uleb(b, q + 1)
                if x != 0: raise ValueError(f'arm local.set {x} at {q} in function {f}')
                remap = last41
            elif op == 0x41: last41, q = sleb(b, q + 1)
            elif op == 0x23: _, q = uleb(b, q + 1); last41 = None
            elif op == 0x10: x, q = uleb(b, q + 1); calls.append((0x10, x))
            elif op == 0x0f: ret = True; q += 1
            elif op == 0x08: _, q = uleb(b, q + 1); thr = True
            elif op == 0x0b: q += 1; break
            else: raise ValueError(f'arm opcode {op:#x} at {q} in function {f}')
        if ret: return (opnd, 'ret', calls[-1][1] if calls else None, calls), q
        if thr: return (opnd, 'throw', None, calls), q
        if remap is not None and not calls: return (opnd, 'remap', remap, calls), q
        raise ValueError(f'arm at {p} in function {f}: neither returns, throws nor remaps')

    def buckets(self, f):
        """a trampoline in L-SLOWCOMPILE's CONTENT-BUCKETED layout (boot.wat $lk_bkbody; a pair link writes it for 16+
        arms): `block $tail` · the guard + hash prologue (its `br_if 0` leaves to $tail) · a `block` per used bucket ·
        `local.get h` · `br_table` (an empty bucket and the default: $tail) · per used bucket: `end` · its arms, in their
        original order · `br $tail` · then `end $tail` and the tail. An arm's bucket is the hash of its key leaf's bytes,
        so every arm that can fire for one runtime name sits in ONE bucket, in the linear chain's order: shadowing is the
        linear rule applied per bucket (`live_arms` per group). -> (the arms of each used bucket, the offset where the tail
        begins, the prologue's calls), or None when the body is not that layout — read strictly: an arm operand in two
        buckets, a br_table label outside the used buckets, a `br` that does not leave to $tail are not that layout."""
        b = self.b; p, e = self._code_start(f)
        if b[p:p + 2] != b'\x02\x40': return None
        q = p + 2; depth = 1; seq = []; pre = []
        while q < e and b[q] != 0x0e:                                        # the prologue, up to the dispatch br_table
            s = self._step(q)
            if s is None: return None
            op, q2, c = s
            if c: pre.append(c)
            if op in (0x02, 0x03, 0x04, 0x06, 0x1f): depth += 1
            elif op == 0x0b:
                depth -= 1
                if depth < 1: return None
            seq.append((op, q)); q = q2
        nu = depth - 1                                                       # the blocks open inside $tail: the used buckets
        if q >= e or nu < 1 or len(seq) < nu + 1 or seq[-1][0] != 0x20 \
           or any(b[x:x + 2] != b'\x02\x40' for _, x in seq[-1 - nu:-1]): return None
        nb, q = uleb(b, q + 1); labels = []
        for _ in range(nb): x, q = uleb(b, q); labels.append(x)
        dflt, q = uleb(b, q)
        if dflt != nu or any(x > nu for x in labels) or sorted({x for x in labels if x < nu}) != list(range(nu)): return None
        groups = []; home = {}
        for r in range(nu):
            if q >= e or b[q] != 0x0b: return None
            q += 1; grp = []
            while q < e and b[q] != 0x0c:
                a = self._arm(q, e, f)
                if a is None: return None
                grp.append(a[0]); q = a[1]
                if home.setdefault(a[0][0], r) != r: return None
            if q >= e: return None
            d, q = uleb(b, q + 1)
            if d != nu - r - 1 or not grp: return None
            groups.append(grp)
        if q >= e or b[q] != 0x0b: return None
        return groups, q + 1, pre

    def call_graph(self, discount=False, names=None, tramps=None):
        """{funcidx: [(opcode, target)]} over every defined function, and the functions whose walk failed. discount: a
        `CALL/utility.call-by-name-<n>` trampoline contributes its LIVE arms' targets only (live_arms — per bucket in the bucketed layout,
        `buckets`) and its tail's calls (and a bucketed prologue's). Phase 2b: `tramps`, the trampolines' funcidx from the
        module's own sealed table (the link's `u.f<n>` trampoline fields, §5.7), names them — a final-form module has no
        `name` section; without it the names (a probe's or a debug copy's) do, as before."""
        g = {}; bad = []; shadowed = 0; ntramps = 0; bucketed = 0
        if tramps is not None: tset = {x for x in tramps if x >= 0}
        else:
            if discount and names is None: names = self.func_names()
            tset = {f for f, nm in (names or {}).items() if nm.startswith('CALL/utility.call-by-name-')}
        for k in range(self.ndef):
            f = self.nimp + k
            if discount and f in tset:
                bk = self.buckets(f)
                if bk: groups, t, pre = bk; bucketed += 1
                else: arms, t = self.arms(f); groups = [arms]; pre = []
                live = []
                for grp in groups:
                    lv, sh = live_arms(grp); live += lv; shadowed += sh
                _, e = self._code_start(f); tail, ok = self._walk(t, e)
                g[f] = pre + [c for a in live for c in a[3]] + tail; ntramps += 1
                if not ok or self.b[e - 1] != 0x0b: bad.append(f)
                continue
            cs, ok = self.walk(f); g[f] = cs
            if not ok: bad.append(f)
        self.shadowed, self.tramps, self.bucketed = shadowed, ntramps, bucketed
        return g, bad

def live_arms(arms):
    """the arms that can run. An arm that ends the call (it returns, or throws the name) on operand X shadows every later
    arm on X: a later compare of X is reached only with local 0 != X — unless a (2b) remap arm in between wrote X into
    local 0. A remap writes a CANONICAL baked leaf (`i32.const C`, $lk_canon), so it can re-open a `const` operand only;
    a `global` operand is a relocated leaf — $lk_put_k gives a leaf a global only when it has no baked twin ($lk_kc), and
    `_start` re-interns its bytes on the heap, never at a baked address — so no remap can make local 0 equal to it.
    Every remap re-opens its const, shadowed or not (a conservative reading). -> (live arms, number shadowed)"""
    closed = set(); live = []; sh = 0
    for a in arms:
        opnd, kind, v, _ = a
        if kind == 'remap':
            closed.discard(('const', v))
            if opnd not in closed: live.append(a)
            continue
        if opnd in closed: sh += 1; continue
        live.append(a); closed.add(opnd)
    return live, sh

def roots(m, table=None):
    """the functions a module's user can reach without a call: every function export, the start function, element
    segments, global inits — and, Phase 2b (§8.2), with the module's table (rows, slots): `_start`, every row's
    funcidx and every slot instead of the exports, since a later link can bind any of them"""
    if table is None: r = {x: 'export ' + nm for nm, k, x, _, _ in m.exports if k == 0}
    else:
        r = {x: 'export ' + nm for nm, k, x, _, _ in m.exports if k == 0 and nm == '_start'}
        for row in table.rows:
            if row['fi'] >= 0: r.setdefault(row['fi'], f'{row["kind"]} row {row["key"]}')
        for s, x in table.slots.items():
            if x >= 0: r.setdefault(x, f'slot {s}')
    if m.start is not None: r.setdefault(m.start, 'start')
    for x in m.elem_funcs: r.setdefault(x, 'element segment')
    for x in m.global_funcs: r.setdefault(x, 'global init')
    return r

def reach(g, rs):
    """BFS from the roots -> {funcidx: parent (None for a root)}"""
    par = {}; q = deque()
    for r in rs:
        if r not in par: par[r] = None; q.append(r)
    while q:
        f = q.popleft()
        for _, x in g.get(f, ()):
            if x not in par: par[x] = f; q.append(x)
    return par
