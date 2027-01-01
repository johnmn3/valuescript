#!/usr/bin/env python3
"""records.py — THE RECORDS TOOL (the tree<->stream bridge, landed as a toolchain piece by flip lane L3 Phase 2 —
the records switch-over's item (f) remainder: pairlink consumes streams, and until this landed, the only bridge
from the checked-in tree was spike/L1-lane Python in coordination data dirs). Lineage: the cloud spike's
records.py -> L1's mint.py (the UNIVERSE RECORDS MINT, Phase 2: the production layout), copied here with its
repo-relative paths re-based and one verb added (`linkstream`). Tooling that moves bytes between THE PORTED
SESSION's record stream (boot.vs: `dump`'s p.rec + m<k>.wasm, the K / Y rows of its cache entries) and the
checked-in layout under a records root (vs/records). Every decision — what a definition's records are, which
constants are leaves, what each depends on, every address — is the session's (or THE LINK's); this file only
re-encodes them.

DELTAS from the spike's writer (Phase 1, the production layout):
  * canonical imports are NAMED BY THE LEAF'S NAME BYTES (the local spike's form): module `l`, field = the leaf's
    name bytes, in the record's own leaf order — not the cloud slice's indexed `l.<k>`. Each module is then
    self-contained for install (the installer interns the leaf bytes); the bundle format is unchanged (it carries
    leaf bytes + site offsets explicitly, so `session_form` still pairs leaves by index).
  * NO `.cwasm` is ever written: wasm + text in git; a `.cwasm` is a per-host install cache.
  * `write` does NOT stamp; `stamps <root>` is a separate final pass over the whole tree.
  * units with no name (the unnamed kind-0 whole-program forms) get NO directory — they are counted and reported,
    never written as `_top/` dirs.

THE LAYOUT (no file is shared by two definitions; no index file exists):
  <root>/<ns>/<def>/          one directory per definition; <ns> and <def> are the name's two halves, percent-escaped
                              (bytes outside [a-z0-9._-] as %XX, a leading '.' too) — case-safe, portable, injective
    record                    text: the definition's identity, source, span digest, modules (role, digest, bytes,
                              kind, closure row), each module's leaves in order, its link class (drop-hc)
    deps                      text: THE SESSION's dependency record — every var its IR reads (ses_deps), one a line,
                              sorted (the entry's own keep/leave-out is session history, so it is not written)
    built/<dep>@<digest12>    empty files, one per dependency that has a record here: the digest of that
                              dependency's `record` file (record_digest: its provenance lines left out) this record was compiled against (a STAMP — a name, not content,
                              so concurrent updates merge as add / delete pairs)
    <role>.wasm               a module in CANONICAL form: every leaf `i32.const <address>` is `global.get <k>` of an
                              imported i32 global in module `l` NAMED BY THE LEAF'S NAME BYTES (the record's leaf
                              order), the `vs.pos` section left out — so the bytes are the same whichever session
                              compiled it and wherever the def sits in its file. NO <role>.cwasm: never in git.
    pos                       text: the module's `vs.pos` marks, lines relative to the form's first line (debug only)

Commands (paths relative to the cwd):
  write  <session-dir> <ses.out> <root> <req>=<source> ...   the session's records into the layout; a definition whose
         source is one of the given files and that the session did not produce from it is removed (a DELETED def)
  bundle <root> <out.bundle> <name>...                       THE INSTALL's input (boot.vs ses_install, "VSRB" 1)
                                                             [--templates: tag 9 after each entry the tree inlines]
  stream <root> <out-dir> <name>...                          a record stream all.rec + m<k>.wasm for THE LINK
  linkstream <root> <out-dir>                                THE BUILDER LINK's stream from the tree alone, in
                                                             merge2's layout (all.rec + m<k>.wasm in <out-dir>):
                                                             one run per corpus file in the corpus order (CORPUS_ORDER),
                                                             the file's definitions in source order (their spans
                                                             matched against the source's forms), EVERY record
                                                             carried — drop-hc records with their modules; the
                                                             link's own drophc pass zeroes them there, exactly
                                                             as it does a generation's stream
  closure <root> <session-dir | d<id>.rec | names> [--out f] THE SELECTION CLOSURE: what a program's records reach over
                                                             the root's records (leaves by the census rule, and deps)
  restream <session-dir> <d<id>.rec> <out-dir> [stem]        the install path's census stream laid out as a program
                                                             link's run (<stem>.rec + r0/m<rk>.wasm): bytes moved
  seal   <root> <artifact> <d<id>.rec> <builder> [closure]   <artifact>.seal: the static artifact bound to its records
  verify <root> <artifact> <artifact.seal>                   the artifact and its sealed records are the root's current
  check  <root> [--builder-of-record <sha>]                  THE PROVENANCE RULE (see `minter` below): span, stamps,
                                                             layout, minter — stale / doubled, each with its reason;
                                                             exit 1 when any record is stale or doubled
  stamps <root>                                              the final pass: every definition's built/ stamps
  stats  <root> [names...]                                   files, bytes, per def
  census <root>                                              THE LAYOUT-CONSTANT CENSUS: load/store immediates per
                                                             immediate (instructions, modules), per family (modules, records)
  layout <root>                                              the back-fill: every record's `layout` line from its modules
  family <root> <value|collection|none>                      the records a change to that layout family re-emits
  minter <root> <sha|unknown>                                the back-fill: the minter line of every record lacking one
"""
import hashlib, json, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..'))   # this tool lives at <repo>/vs/toolchain/records.py
# the ValueScript tree's root: <repo>/vs when this tool lives there (the language nested in atom.broker), else the tool's
# own parent (the language as its own repository). MEASURED before (2026-11-22, the standalone valuescript checkout):
# `evestream` opened /home/user/vs/src/vs/interop.vs — the served stream never minted outside the nested layout
VSDIR = (os.path.join(REPO, 'vs')
         if os.path.isfile(os.path.join(REPO, 'vs', 'toolchain', 'records.py')) else os.path.abspath(os.path.join(HERE, '..')))
sys.path.insert(0, os.path.join(HERE, '../scripts/the-link'))
import wasmlite as W  # noqa: E402

PLACEHOLDER = 0x40000000          # placeholder(k) = PLACEHOLDER + 8k: a 5-byte i32.const, 8-aligned, past any heap leaf

# ── LEB / section helpers ──────────────────────────────────────────────────────────────────────────────────────────
def uleb(b, p):
    v = s = 0
    while True:
        x = b[p]; p += 1; v |= (x & 0x7f) << s; s += 7
        if not x & 0x80: return v, p

def sleb(b, p):
    v = s = 0
    while True:
        x = b[p]; p += 1; v |= (x & 0x7f) << s; s += 7
        if not x & 0x80:
            if x & 0x40 and s < 64: v -= 1 << s
            return v, p

def enc_u(v):
    out = bytearray()
    while True:
        x = v & 0x7f; v >>= 7
        if v: out.append(x | 0x80)
        else: out.append(x); return bytes(out)

def enc_s5(v):
    """v as a 5-byte padded signed LEB (0 <= v < 2^31): boot.vs ses_put5's width"""
    assert 0 <= v < 1 << 31
    return bytes([(v & 0x7f) | 0x80, ((v >> 7) & 0x7f) | 0x80, ((v >> 14) & 0x7f) | 0x80, ((v >> 21) & 0x7f) | 0x80,
                  (v >> 28) & 0x07])

def sections(b):
    assert b[:4] == b'\0asm', 'not a wasm module'
    p = 8; out = []
    while p < len(b):
        sid = b[p]; sz, q = uleb(b, p + 1); out.append((sid, b[q:q + sz])); p = q + sz
    return out

def assemble(secs):
    out = bytearray(b'\0asm\x01\0\0\0')
    for sid, pay in secs: out += bytes([sid]) + enc_u(len(pay)) + pay
    return bytes(out)

def custom_name(pay):
    n, p = uleb(pay, 0); return pay[p:p + n], pay[p + n:]

class _Stepper:   # wasmlite's $lk_rewrite walk over a bytes object
    def __init__(self, b): self.b = b
    def step(self, p):
        s = W.Module._step(self, p)
        if s is None: raise ValueError(f'an opcode THE LINK walk does not carry at {p}: 0x{self.b[p]:02x}')
        return s

def import_entries(pay):
    n, p = uleb(pay, 0); out = []
    for _ in range(n):
        s = p
        l, p = uleb(pay, p); mod = pay[p:p + l]; p += l
        l, p = uleb(pay, p); fld = pay[p:p + l]; p += l
        k = pay[p]; p += 1
        if k == 0: _, p = uleb(pay, p)
        elif k == 1: p += 1; fl = pay[p]; p += 1; _, p = uleb(pay, p); p = uleb(pay, p)[1] if fl & 1 else p
        elif k == 2:
            fl = pay[p]; p += 1; _, p = uleb(pay, p)
            if fl & 1: _, p = uleb(pay, p)
        elif k == 3: p += 2
        elif k == 4: p += 1; _, p = uleb(pay, p)
        out.append((mod.decode('latin1'), fld.decode('latin1'), k, pay[s:p]))
    return out

def code_bodies(pay):
    n, p = uleb(pay, 0); out = []
    for _ in range(n):
        sz, q = uleb(pay, p); out.append(pay[q:q + sz]); p = q + sz
    return out

def body_split(body):
    """-> (the locals prefix, the instructions)"""
    n, p = uleb(body, 0)
    for _ in range(n): _, p = uleb(body, p); p += 1
    return body[:p], body[p:]

def walk(instr):
    """yield (offset, next offset, opcode) over an instruction sequence"""
    st = _Stepper(instr); p = 0
    while p < len(instr):
        op, q, _ = st.step(p); yield p, q, op; p = q

def calls_to(module, names):
    """does any body `call` / `return_call` a function import named in names?"""
    secs = sections(module); imps = []
    for sid, pay in secs:
        if sid == 2: imps = [m + '.' + f for (m, f, k, _) in import_entries(pay) if k == 0]
    want = {i for i, f in enumerate(imps) if f in names}
    if not want: return False
    for sid, pay in secs:
        if sid != 10: continue
        for body in code_bodies(pay):
            _, ins = body_split(body)
            for p, q, op in walk(ins):
                if op in (0x10, 0x12) and uleb(ins, p + 1)[0] in want: return True
    return False

# ── provenance: the layout family (Act 3 U3.3) ─────────────────────────────────────────────────────────────────────
# A record's `layout` line says which memory-layout family its modules BAKE, by the census rule (the 2026-10-29
# layout-constant census, model-migration-audit-STATUS.md "2:29 – 2:40 PM"): the `offset=` immediate of every load /
# store (0x28–0x3e, and the 0xfe atomics but fence) in every module of the record. value = the value representation's
# words (offsets 0 4 16 24 28: the box's CID word and payload, the fn / closure words); collection = the collection
# layout (256 the ExtCID body, 325 the HAMT root's payload, 32 the SHA field). The line is one of
#   layout value · layout collection · layout value collection · layout none   (none: no load or store at all)
# plus ` other=<imm>,…` when a module bakes an immediate of neither family (`check` reports it: such a record cannot
# be priced by family). A C3 change to a family re-emits exactly the records tagged with it (`family`).
# Provenance lines say how a record was produced, not what it links: `record_digest` — the digest a `built/` stamp
# and a seal name — leaves them out, so adding or changing one moves no dependent's stamp.
# EVE-IN-LANDING-PLAN E3 (2026-11-19): eve's closure, minted as records, bakes value-representation words the
# 2026-10-29 census never met in the compiler's thirteen — the closure block's cid word (+20: the session mint's
# `(i32.load +20 (h.V cid))`, backend.vs d-emit-mkclo) and a call pack's argument slots past the second ('pak ':
# args from +24, four bytes each, up to eight: +32 … +52; +32 is also the collection family's SHA field) — and a LONG
# box's mark words (+8 'UPA2', +12, its long at +24: backend.vs d-lng-of / jit_wasm.vs w5-emit-lng-of). MEASURED: 250 of
# eve's records were `other=` (8 · 12 · 20 · 36 · 40 · 44 · 48) and none of the thirteen's 5,973 bakes any of them, so no
# existing tag moves.
# RACE-NK (2026-11-20, the main merge's re-mint): six `__line-fold1` records of the race's F1 line fold (clojure.lang.Murmur3
# char-units, eve.net.ed25519 mod-l, java.lang.Object string-hash, java.lang.String units) bake 328 · 332 · 336 — words
# beside 325, the HAMT root's payload; which family owns them is not yet read, so they sit in BOTH (a record tagged with
# both re-mints on either family's change — the conservative tag).
LAYOUT_VALUE = (0, 4, 8, 12, 16, 20, 24, 28, 36, 40, 44, 48, 52, 328, 332, 336)
LAYOUT_COLLECTION = (256, 325, 32, 328, 332, 336)
# `order` (a unit's place in its form's run, evestream's sort) rides with them outside the digest: it is the record's
# position, no byte of its output — MEASURED (2026-11-19): with it inside, a harvest by the next builder of a form whose
# module bytes were unchanged read as changed output, its minter replaced instead of cut off, and the file UNVERIFIED
PROVENANCE = ('layout ', 'minter ', 'order ')

def record_digest(raw):
    """sha256 of a `record` file's bytes with its provenance lines left out (the stamps' and seals' digest)"""
    if isinstance(raw, str): raw = raw.encode('latin1')
    keep = [l for l in raw.split(b'\n') if not any(l.startswith(k.encode()) for k in PROVENANCE)]
    return sha(b'\n'.join(keep))

# ── provenance: the minter (Act 3 U3.4) ──────────────────────────────────────────────────────────────────────────
# A record's `minter` line names the builder whose output its bytes are, by the sha256 of that builder's wasm:
#   minter <sha256>                          the builder that minted these bytes
#   minter <sha256> cutoff=<sha256>[,…]      … and the builders whose later re-mint reproduced them exactly (the early
#                                            cutoff: the record's digest was unchanged, so no stamp moved)
#   minter <sha256> diverged=<sha256>        a re-mint by <sha256> changed these bytes while the record's span and every
#                                            dependency it was stamped against stayed the same: the two builders EMIT
#                                            DIFFERENTLY (refutes their equivalence; `write` writes it, `mark_divergence`)
#   minter unknown                           the receipts do not establish it (`check` reports it STALE)
# `write` takes the minter from VS_RECORDS_MINTER (mint-records sets it from --builder) or `--minter=<sha>`.
# THE PROVENANCE RULE (`check`): a record is valid while its span digest is a form of its source, its built/ stamps
# (var, macro and template edges alike) name its dependencies' current records, its layout tag is the family its
# modules bake, and its minter is the tree's builder of record B or a builder Y SHOWN equivalent to B FOR ITS FILE:
# some record of the same source carries both (minted by one, `cutoff=` the other: a byte-equal re-mint; or both as
# `cutoff=`s of one record: each reproduced the same bytes), and NO
# record anywhere carries a divergence between them (`diverged=`: evidence refutes equivalence). Evidence is per
# file because an emitter difference is per form: equality shown on one file says nothing about another, and a file
# whose records were copied from a fresh-root mint (no history, so no cutoff) reads UNVERIFIED until re-minted into
# the tree. B is the builder that minted the most records (or `--builder-of-record`). Any other record is STALE with
# the reason: a hybrid tree is detected, not an honour-system violation.
MINTER_ENV = 'VS_RECORDS_MINTER'

def parse_minter(raw, full=False):
    """(primary, [cutoffs]) — with full, (primary, [cutoffs], [diverged]) — from a record's text; None without a line"""
    if isinstance(raw, bytes): raw = raw.decode('latin1')
    for l in raw.split('\n'):
        if l.startswith('minter '):
            f = l.split(' '); cut = []; div = []
            for kv in f[2:]:
                if kv.startswith('cutoff='): cut = [x for x in kv[7:].split(',') if x]
                if kv.startswith('diverged='): div = [x for x in kv[9:].split(',') if x]
            return (f[1], cut, div) if full else (f[1], cut)
    return None

def snapshot(root):
    """{name: (record text, {dep: stamp digest12})} — the tree before a write, for mark_divergence"""
    out = {}
    if not os.path.isdir(root): return out
    for _, _, d in all_defs(root):
        raw = open(os.path.join(d, 'record'), 'rb').read().decode('latin1'); bd = os.path.join(d, 'built'); st = {}
        if os.path.isdir(bd):
            for f in os.listdir(bd): dep, dg = f.rsplit('@', 1); st[unesc(dep)] = dg
        out[raw.split('\n')[1][5:]] = (raw, st)
    return out

def _span_line(raw):
    return next((l for l in raw.split('\n') if l.startswith('span ')), None)

def mark_divergence(root, snap, names, minter):
    """after a write: a record `minter` replaced whose output changed while its span and every dependency it was
    stamped against are the same (each dependency's record digest is still the one its old stamp names) is EMITTER
    DIVERGENCE — its minter line gains `diverged=<the old minter>`. A changed dependency explains the change instead
    (an edit, or the dependency's own divergence, marked on it). -> the names marked"""
    if not minter or minter == 'unknown': return []
    cur = {}
    def dig12(n):
        if n not in cur:
            rp = os.path.join(def_dir(root, n), 'record')
            cur[n] = record_digest(open(rp, 'rb').read())[:12] if os.path.exists(rp) else None
        return cur[n]
    marked = []
    for n in names:
        if n not in snap: continue
        old, stamps = snap[n]; rp = os.path.join(def_dir(root, n), 'record')
        if not os.path.exists(rp): continue
        new = open(rp, 'rb').read().decode('latin1')
        om = parse_minter(old)
        if om is None or om[0] in (minter, 'unknown') or record_digest(old) == record_digest(new): continue
        if _span_line(old) is None or _span_line(old) != _span_line(new): continue
        if any(dig12(dep) != dg for dep, dg in stamps.items()): continue
        lines = [l for l in new.split('\n') if l and not l.startswith('minter ')]
        open(rp, 'wb').write(('\n'.join(lines) + f'\nminter {minter} diverged={om[0]}\n').encode('latin1'))
        marked.append(n)
    return marked

def with_minter(rec, old, minter):
    """rec (a fresh record text, no minter line) with its minter line: a re-mint whose output digest equals the old
    record's keeps the old minter and adds this builder as a cutoff (the early cutoff); any other write is this builder's"""
    minter = minter or 'unknown'
    rec = ''.join(l + '\n' for l in rec.split('\n') if l and not l.startswith('minter '))
    if old is not None and record_digest(old) == record_digest(rec):
        om = parse_minter(old)
        p, cut = om if om else ('unknown', [])
        if minter != p and minter not in cut and minter != 'unknown': cut = cut + [minter]
        return rec + f'minter {p}' + (f' cutoff={",".join(cut)}' if cut else '') + '\n'
    return rec + f'minter {minter}\n'

def carry_provenance(d, old):
    """a definition directory just replaced by a parallel mint's copy: its minter line merged with the old record's"""
    rp = os.path.join(d, 'record'); raw = open(rp, 'rb').read().decode('latin1')
    m = parse_minter(raw)
    new = with_minter(raw, old if isinstance(old, str) else old.decode('latin1'), m[0] if m else None)
    if new != raw: open(rp, 'wb').write(new.encode('latin1'))

def mem_offsets(module, out=None):
    """{offset immediate: instruction count} over every load / store / atomic memory access of a module's bodies"""
    out = {} if out is None else out
    if not module: return out
    for sid, pay in sections(module):
        if sid != 10: continue
        for body in code_bodies(pay):
            _, ins = body_split(body)
            for p, q, op in walk(ins):
                if 0x28 <= op <= 0x3e: r = p + 1
                elif op == 0xfe:
                    sub, r = uleb(ins, p + 1)
                    if sub == 3: continue                 # atomic.fence: no memarg
                else: continue
                _, r = uleb(ins, r); off, _ = uleb(ins, r)
                out[off] = out.get(off, 0) + 1
    return out

def layout_family(offs):
    """the `layout` line's value for a record whose modules' immediates are offs (mem_offsets over them all)"""
    fam = [f for f, s in (('value', LAYOUT_VALUE), ('collection', LAYOUT_COLLECTION)) if any(o in offs for o in s)]
    other = sorted(o for o in offs if o not in LAYOUT_VALUE and o not in LAYOUT_COLLECTION)
    return ' '.join(fam or ['none']) + (' other=' + ','.join(map(str, other)) if other else '')

# ── canonical (position-independent) form ──────────────────────────────────────────────────────────────────────────
def canonical(module, leaves):
    """the session's module (leaves as i32.const <address>) -> (canonical bytes, leaf order [address…], vs.pos payload).
    leaves: the record's leaf list in stream order, [(address, name bytes)…]. Every leaf site becomes `global.get <k>`
    of an imported i32 global in module `l` NAMED BY THE LEAF'S NAME BYTES, k the leaf's place in the record's own
    leaf order (the local spike's canonical form; the cloud slice indexed the imports `l.<k>` instead)."""
    secs = sections(module); pos = None; out = []
    addr_idx = {}; names = []
    for a, lb in leaves:
        assert a not in addr_idx, f'a leaf address twice in one record: {a}'
        addr_idx[a] = len(names); names.append(lb)
    assert len(set(names)) == len(names), 'two leaves of one record share name bytes — their imports cannot be told apart'
    addrs = set(addr_idx); seen = set(); i64_sites = 0
    for sid, pay in secs:
        assert sid not in (6, 11), f'a record module with a global or data section (section {sid})'
        if sid == 0:
            nm, rest = custom_name(pay)
            if nm == b'vs.pos': pos = rest; continue
        if sid == 10:
            bodies = []
            for body in code_bodies(pay):
                pre, ins = body_split(body); nb = bytearray(pre)
                for p, q, op in walk(ins):
                    if op == 0x41:
                        v, _ = sleb(ins, p + 1)
                        if v in addrs:
                            seen.add(v)
                            nb += b'\x23' + enc_u(addr_idx[v]); continue
                    elif op == 0x42:
                        v, _ = sleb(ins, p + 1)
                        if v in addrs: i64_sites += 1
                    nb += ins[p:q]
                bodies.append(enc_u(len(nb)) + bytes(nb))
            pay = enc_u(len(bodies)) + b''.join(bodies)
        out.append([sid, pay])
    assert i64_sites == 0, f'{i64_sites} leaf sites are i64.const — the canonical form carries i32 leaves only'
    missing = addrs - seen
    assert not missing, f'leaves the stream names that no i32.const holds: {sorted(missing)[:4]}'
    order = [a for a, _ in leaves]
    for s in out:
        if s[0] == 2:
            ents = import_entries(s[1])
            assert all(k != 3 for (_, _, k, _) in ents), 'a record module importing a global'
            s[1] = enc_u(len(ents) + len(order)) + b''.join(e[3] for e in ents) + b''.join(
                enc_u(1) + b'l' + enc_u(len(lb)) + lb + b'\x03\x7f\x00' for lb in names)
    if order and not any(s[0] == 2 for s in out):
        raise AssertionError('leaves but no import section')
    return assemble([tuple(s) for s in out]), order, pos

def session_form(canon, nleaf):
    """canonical bytes -> (the session's form: leaf k as a 5-byte i32.const placeholder(k), [sites of leaf k: offsets])"""
    secs = sections(canon); sites = [[] for _ in range(nleaf)]; out = []
    for sid, pay in secs:
        if sid == 2:
            ents = import_entries(pay); keep = [e for e in ents if not (e[0] == 'l' and e[2] == 3)]
            assert len(ents) - len(keep) == nleaf, 'the leaf imports and the record disagree'
            pay = enc_u(len(keep)) + b''.join(e[3] for e in keep)
        if sid == 10:
            bodies = []; rel = []   # per body: [(leaf k, offset of its 5-byte immediate within the body record)]
            for body in code_bodies(pay):
                pre, ins = body_split(body); nb = bytearray(pre); bs = []
                for p, q, op in walk(ins):
                    if op == 0x23:
                        g, _ = uleb(ins, p + 1)
                        assert g < nleaf, 'a global.get past the leaves'
                        nb += b'\x41'; bs.append((g, len(nb))); nb += enc_s5(PLACEHOLDER + 8 * g); continue
                    nb += ins[p:q]
                hdr = enc_u(len(nb)); bodies.append(hdr + bytes(nb)); rel.append([(g, len(hdr) + o) for g, o in bs])
            pay = enc_u(len(bodies)) + b''.join(bodies)
            code_rel = (enc_u(len(bodies)), bodies, rel)
        out.append((sid, pay))
    mod = assemble(out)
    # absolute offsets: find the code section's payload start
    p = 8
    for sid, pay in out:
        sz = enc_u(len(pay)); start = p + 1 + len(sz)
        if sid == 10:
            cnt, bodies, rel = code_rel; o = start + len(cnt)
            for bd, r in zip(bodies, rel):
                for g, off in r: sites[g].append(o + off)
                o += len(bd)
        p = start + len(pay)
    for g, ss in enumerate(sites):
        for o in ss: assert mod[o - 1] == 0x41 and sleb(mod, o)[0] == PLACEHOLDER + 8 * g
    return mod, sites

# ── names, paths, digests ──────────────────────────────────────────────────────────────────────────────────────────
SAFE = set(b'abcdefghijklmnopqrstuvwxyz0123456789._-')
def esc(s):
    b = s.encode('utf-8'); out = []
    for i, c in enumerate(b):
        out.append(chr(c) if c in SAFE and not (i == 0 and c == 0x2e) else '%%%02x' % c)
    return ''.join(out)

def unesc(s): return re.sub(r'%([0-9a-f]{2})', lambda m: chr(int(m.group(1), 16)), s).encode('latin1').decode('utf-8')

def split_name(name):
    i = name.find('/', 1) if not name.startswith('/') else -1
    return (name[:i], name[i + 1:]) if i > 0 else ('_', name)

def def_dir(root, name):
    ns, n = split_name(name); return os.path.join(root, esc(ns), esc(n))

def sha(b): return hashlib.sha256(b).hexdigest()

def qbytes(b):
    out = []
    for c in b:
        if c in (0x22, 0x5c): out.append('\\' + chr(c))
        elif 32 <= c < 127: out.append(chr(c))
        else: out.append('\\x%02x' % c)
    return '"' + ''.join(out) + '"'

def unq(s):
    assert s[0] == '"' and s[-1] == '"'; s = s[1:-1]; out = bytearray(); i = 0
    while i < len(s):
        if s[i] == '\\':
            if s[i + 1] == 'x': out.append(int(s[i + 2:i + 4], 16)); i += 4
            else: out.append(ord(s[i + 1])); i += 2
        else: out += s[i].encode('latin1'); i += 1
    return bytes(out)

# ── the session's output ───────────────────────────────────────────────────────────────────────────────────────────
def parse_prec(b):
    p = 0; recs = []; clos = []
    while p < len(b):
        t, p = uleb(b, p)
        if t == 0: continue
        if t == 1:
            form, p = uleb(b, p); kind, p = uleb(b, p); nl, p = uleb(b, p); name = b[p:p + nl].decode('latin1'); p += nl
            lc, p = uleb(b, p); lv = []
            for _ in range(lc):
                a, p = uleb(b, p); ll, p = uleb(b, p); lv.append((a, b[p:p + ll])); p += ll
            ml, p = uleb(b, p); recs.append(dict(form=form, kind=kind, name=name, leaves=lv, modlen=ml))
        elif t == 2:
            n, p = uleb(b, p)
            for _ in range(n):
                l, p = uleb(b, p); cid = b[p:p + l].decode('latin1'); p += l; a, p = uleb(b, p); c, p = uleb(b, p)
                clos.append((cid, a, c))
        else: raise ValueError(f'p.rec: tag {t} at {p}')
    return recs, clos

def parse_rows(path):
    rows = []
    for line in open(path, encoding='latin1'):
        f = line.rstrip('\n').split(' ', 7)
        if len(f) >= 2 and len(f[0]) == 1 and f[0] in 'VCNTDKYEISRJA': rows.append(f)
    return rows

def units_of(sdir, out, reqsrc, every=False):
    """the definitions a session's dump holds, by its rows: [{name, source, r0, nr, span, deps}] — for each source the
    units of its LATEST load (a C row answers with the earlier entry's records); with every (THE SESSION's per-form
    harvest, `write --forms`), the units of EVERY request mapped, each request one form of its source"""
    rows = parse_rows(out); recs, clos = parse_prec(open(os.path.join(sdir, 'p.rec'), 'rb').read())
    ys = {}; kinfo = {}; req_end = {}; units_by_req = {}; c_by_req = {}; js = {}
    for f in rows:
        tag = f[0]
        if tag == 'Y': ys.setdefault(int(f[1]), []).append((f[7], int(f[2])))
        elif tag == 'J': js.setdefault(int(f[1]), []).append(f[7])   # THE TEMPLATE EDGE: a template the form inlined
        elif tag == 'K':
            r0, nr, s, e, j, nd = map(int, f[1:7]); kinfo[r0] = dict(name=f[7], r0=r0, nr=nr, s=s, e=e, deps=ys.pop(r0, []))
        elif tag == 'D': req_end[int(f[1])] = int(f[6])
        elif tag == 'C': c_by_req.setdefault(int(f[1]), []).append((int(f[4]), int(f[3]), f[7]))
    starts = {}; prev = 0
    for rid in sorted(req_end): starts[rid] = (prev, req_end[rid]); prev = req_end[rid]
    for r0, k in kinfo.items():   # the request that compiled each entry: its source bytes give the span and form line
        k['req'] = next((rid for rid, (lo, hi) in starts.items() if lo <= r0 < hi), None)
    # THE DEFERRED EMIT's bodies (`session lazy`, then one `emit`: toolchain/eve-mint): a defn a request analyzed but
    # nothing reached is framed by the `emit` request, which maps to no source — its entry joins the unit of the request
    # whose V row named the definition (its last), so the record holds the definition's meta and its body together.
    # MEASURED before (eve-mint under lazy with no emit): 1,550 of eve's 2,419 definitions were meta-only records
    vdef = {}
    for f in rows:
        if f[0] == 'V' and f[7].startswith("#'"): vdef[f[7][2:]] = int(f[1])
    late = {}   # definer request -> [(name, [record indices], deps)]: the records no K row covers go by their names —
    # `emit` writes no K row, nor does a load request for a pending defn its form reached (lazy frames it there)
    kcov = set(); walked = set(); orphan_clo = []
    # a name no V row gives (a deftype's generated ->T, a defprotocol's method bodies — the forms' V rows name the type
    # or the protocol): its definer is the FIRST mapped request whose records hold the name as a leaf — the statement or
    # meta that introduced it, ahead of every caller. MEASURED before: ->FlatRow and -sio-cas-i32!, framed by `emit`,
    # were dropped (at.vs: 176 unresolved callees)
    firstleaf = {}
    for rid in sorted(starts):
        if rid not in reqsrc: continue
        lo, hi = starts[rid]
        for i in range(lo, hi):
            for _, lb in recs[i]['leaves']:
                t = lb.decode('latin1')
                if ('/' in t[1:] or t.startswith('clo-')) and t not in firstleaf: firstleaf[t] = rid
    for r0, k in kinfo.items(): kcov.update(range(r0, r0 + k['nr']))
    for rid, (lo, hi) in starts.items():
        cur = None
        for i in range(lo, hi):
            if i in kcov: cur = None; continue
            r = recs[i]
            if r['kind'] in (1, 2, 3, 4) and not r['name'].startswith('clo-'):
                dr = vdef.get(r['name'])
                if dr is None and r['name'].startswith('\x01va'): dr = vdef.get(r['name'][3:])   # a rest arm: its defn's
                if dr is None and rid not in reqsrc: dr = firstleaf.get(r['name'])
                cur = r['name'] if dr in reqsrc else None   # its own request too: a defmacro's body framed for its load
                if cur is not None:
                    late.setdefault(dr, []).append((cur, [i], None)); kcov.add(i); walked.add(i); curdr = dr; curform = r['form']
            elif cur is not None and r['form'] == curform:   # a lifted closure or a statement record of the SAME form as
                # its definition: the definition's. A record of a later form is that form's — MEASURED before: the
                # deftype expansion's registrations were swallowed into eve.vec/EveVector-type-key (the form before),
                # and at.vs tripped a NullPointerException where the session's own dump runs
                late[curdr][-1][1].append(i); kcov.add(i); walked.add(i)
            else:
                cur = None
                # a lifted closure no definition of its own form precedes (`emit` framed it, its minter a statement of a
                # load request): its own unit, in the request whose records first name its cid — its minter's. MEASURED
                # before: clo-8591bbddc1ea34d3 (a deftype's protocol extension) was dropped and at.vs tripped on its name
                if r['name'].startswith('clo-') and i not in kcov: orphan_clo.append(i)
    # a lifted closure no definition of its own form precedes: its home is its MINTER's — the first record that names its
    # cid as a leaf, followed up (a closure minted by a closure, a body `emit` framed) to the definition it belongs to and
    # that definition's request. MEASURED before: clo-8591bbddc1ea34d3 (a deftype's protocol extension) was dropped and
    # at.vs tripped on its name; then 497 closures minted inside emitted bodies
    import bisect
    owner = {}
    for i, r in enumerate(recs):
        for _, lb in r['leaves']:
            if lb.startswith(b'clo-'):
                t = lb.decode('latin1')
                if t not in owner and t != r['name']: owner[t] = i
    wlo = sorted((lo, rid) for rid, (lo, hi) in starts.items())
    def win(i):
        j = bisect.bisect_right([x[0] for x in wlo], i) - 1
        return wlo[j][1] if j >= 0 else None
    def home(i, depth=0):
        r = recs[i]; nm = r['name']
        if r['kind'] in (1, 2, 3, 4) and not nm.startswith('clo-') and nm:
            dr = vdef.get(nm) or (vdef.get(nm[3:]) if nm.startswith('\x01va') else None) or firstleaf.get(nm)
            if dr in reqsrc: return dr
        if nm.startswith('clo-') and depth < 12 and nm in owner: return home(owner[nm], depth + 1)
        w = win(i)
        return w if w in reqsrc else None
    for i in orphan_clo:
        h = home(i)
        if h is not None:
            late.setdefault(h, []).append((recs[i]['name'], [i], None)); kcov.add(i); walked.add(i)
    # … and a defn a LATER request reached (lazy frames it there, its K row in that request's window): it joins its
    # definer's unit too. MEASURED before (eve-mint lazy + emit): `(defn interface! …)` framed by the next form's call
    # `(interface! "clojure.lang.Seqable" [])` was written under that 38-byte statement with no module
    moved = set()
    for r0, k in kinfo.items():
        dr = vdef.get(k['name'])
        if k['req'] in reqsrc and dr in reqsrc and dr != k['req']:
            late.setdefault(dr, []).append((k['name'], list(range(r0, r0 + k['nr'])), k['deps']))
            moved.add(r0)
    # the LATEST request of each source is the one written
    latest = {}
    for rid, (src, _) in sorted(reqsrc.items()): latest[src] = rid
    targets = sorted((rid, src) for rid, (src, _) in reqsrc.items()) if every else [(rid, src) for src, rid in latest.items()]
    result = {}
    for rid, src in targets:
        lo, hi = starts[rid]; units = []
        covered = set()
        for r0, k in kinfo.items():
            if lo <= r0 < hi:
                covered.update(range(r0, r0 + k['nr']))
                if r0 not in moved: units.append(dict(k, source=src))
        for r0, nr, nm in c_by_req.get(rid, []):
            covered.update(range(r0, r0 + nr))
            if r0 not in kinfo:   # an entry the session INSTALLED (the bundle, THE SESSION's harvest): its record stands
                units.append(dict(name=nm, r0=r0, nr=nr, s=None, e=None, deps=None, source=src, req=rid, held=True)); continue
            k = kinfo[r0]; units.append(dict(k, source=src))
        # the records no entry covers: one unit per form index
        groups = {}
        for i in range(lo, hi):
            if i in covered or i in walked: continue
            groups.setdefault(recs[i]['form'], []).append(i)
        for form, idxs in sorted(groups.items()):
            named = [recs[i]['name'] for i in idxs if recs[i]['kind'] in (1, 2, 3, 4) and not recs[i]['name'].startswith('clo-')]
            units.append(dict(name=named[0] if named else None, r0=idxs[0], nr=len(idxs), idxs=idxs, s=None, e=None,
                              deps=None, source=src, req=rid))
        for nm, idx, dps in late.get(rid, []):
            u = next((u for u in units if u['name'] == nm), None)
            if u is None:
                if idx: units.append(dict(name=nm, r0=idx[0], nr=len(idx), idxs=idx, s=None, e=None, deps=dps, source=src,
                                          req=rid))
                continue
            u['idxs'] = (u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))) + idx
            if dps: u['deps'] = (u['deps'] or []) + dps
        # THE ORDER IN ITS FORM: the unit's place among the units of ITS OWN FORM, by their first records — the order a
        # form's definitions and statements ran in (a deftype's expansion: its statements before a value that reads
        # what they registered). MEASURED before: eve.vec/EveVector-type-key ran ahead of eve.vec/__form43 (by name)
        # and at.vs tripped a NullPointerException at its load. A RANK, not a record index: the index counted every
        # record the session wrote before the unit in its request — another form's lazily framed bodies, the forms a
        # split shard blanked — so the same form read `order 7` in the serial eve mint and `order 8` in a split one, and
        # a partitioned mint's shard wrote `order 4` for the serial's 12 (MEASURED 2026-11-22/23,
        # docs/build-as-library.md §2, §4). A body framed outside its request (THE DEFERRED EMIT) ranks after the
        # form's own units, by name — where the session framed it is the session's history, not the form's.
        groups = {}
        for u in units:
            u['inline'] = js.get(u['r0'], [])
            first = (u.get('idxs') or [u['r0']])[0]
            # A `--forms` REQUEST IS ONE SOURCE FORM, whatever its records' form numbers say: the session unrolls a top-level
            # `do` and a macro's expansion into forms of their own (boot.vs, ses-top-unroll) and numbers each apart, so
            # ranked by that number every one of them was first in its form and the load ran them by name. The rank there
            # is the place among the units that RUN something (a value, a statement); a unit of functions alone runs
            # nothing and reads 0, so where the session framed a function moves no statement's rank
            if not lo <= first < hi: key = ('late',)
            elif not every: key = ('own', recs[first]['form'])
            else: key = ('own',) if any(recs[i]['kind'] in (0, 2) for i in (u.get('idxs') or range(u['r0'], u['r0'] + u['nr']))) else ('fn',)
            groups.setdefault(key, []).append((first, u))
        # A LATE BODY'S ORDER IS ONE VALUE, 1000000 (2026-11-23): its rank among the request's late units counted the
        # bodies THIS session framed there, and a sliced emit's session frames a subset — MEASURED (eve's first 75 files,
        # serial against 4 slices): 101 records apart, `order 1000001` against `order 1000000`, nothing else. Every
        # consumer sorts a form's units by (order, name) (evestream), so one value for every late unit is the same
        # load order the name-sorted rank gave, whatever session framed which body; a body re-homed by reach (below)
        # was already written 1000000
        for key, us in groups.items():
            us.sort(key=(lambda fu: fu[0]) if key[0] == 'own' else (lambda fu: fu[1]['name'] or ''))
            for rank, (_, u) in enumerate(us):
                u['seq'] = {'own': rank, 'fn': 0, 'late': 1000000}[key[0]]
        result.setdefault(src, []).extend(units)
    if every:
        # A DEFINITION FRAMED BY REACH GOES HOME (`write --forms`): a pending root THE DEFERRED EMIT framed in another
        # request's window — a macro's load reached it, a later form named it — landed in that request's unit, so the same
        # definition was filed under whichever request framed it first. MEASURED 2026-11-23 (eve's first 75 files, serial
        # against a split): eve.core/-nth and -lookup's bodies one unit under the caching-hash defmacro's form serially,
        # -nth under its defprotocol form and -lookup on its own in a split group. So every named fn record a request
        # did not analyze (no V row there) leaves for its own unit in the request of its V row, else in the earliest
        # request whose records name it, else where it was framed
        vreqs = {}
        for f in rows:
            if f[0] == 'V' and f[7].startswith("#'"): vreqs.setdefault(f[7][2:], set()).add(int(f[1]))
        wh0 = {}
        for src, us in result.items():
            for u in us:
                for i in (u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))):
                    wh0[i] = u.get('req') if isinstance(u.get('req'), int) else 1 << 30
        # … the request that ANALYZED it: a deferred root's records carry its root's form index (ses_frame restores the
        # pending entry's), and a K record of the same root names that index's request. MEASURED: java.lang.Object/
        # string-hash has no V row of its own (the defn's root is a `do` whose first def, string-hash__line-fold1, the V
        # row names); its records carry the form index of fold1's K record, in java/lang/Object.vs's request
        form2req = {}
        for r0, k in kinfo.items():
            if k.get('req') in reqsrc: form2req.setdefault(recs[r0]['form'], k['req'])
        # … in ITS NAMESPACE'S FILE: a definition lives in the file whose ns is its name's — the request there whose root
        # framed it (form2req), else the earliest request of that file that names it or analyzed it, else the file's
        # first; a name whose namespace no mapped file holds goes by its V row, else by the earliest request naming it
        ns_src = {}
        for rid, (src_, _) in reqsrc.items():
            if src_ in ns_src.values(): continue
            sp = os.path.join(VSDIR, src_)
            mm = re.search(rb'\(ns\s+([^\s()\[\]{}]+)', open(sp, 'rb').read()) if os.path.exists(sp) else None
            if mm: ns_src[mm.group(1).decode('latin1')] = src_
        names_in = {}
        for j, rq in wh0.items():
            for _, lb in recs[j]['leaves']:
                names_in.setdefault(lb.decode('latin1'), set()).add(rq)
        def home_req(nm, ix):
            bare = nm[3:] if nm.startswith('\x01va') else nm
            src_ = ns_src.get(bare.split('/', 1)[0]) if '/' in bare else None
            if src_ is not None:
                mine = sorted(r for r, (s2, _) in reqsrc.items() if s2 == src_)
                for i in ix:
                    r = form2req.get(recs[i]['form'])
                    if r is not None and reqsrc[r][0] == src_: return r
                for r in mine:
                    if r in vreqs.get(nm, ()) or r in names_in.get(nm, ()): return r
                return mine[0]
            if nm in vreqs: return max(vreqs[nm])
            return first_name.get(nm)
        first_name = {}
        for j, rq in wh0.items():
            for _, lb in recs[j]['leaves']:
                t = lb.decode('latin1')
                if '/' in t[1:] and not t.startswith('clo-') and (t not in first_name or rq < first_name[t]):
                    first_name[t] = rq
        moved_out = {}   # name -> [record indices]
        for src in list(result):
            keep_units = []
            for u in result[src]:
                if u.get('held') or not u.get('name') or u['name'].startswith('clo-') or '/__form' in u['name']:
                    keep_units.append(u); continue
                idxs = u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))
                own = (u['name'], '\x01va' + u['name'])
                stay, go = [], {}
                for i in idxs:
                    nm = recs[i]['name']
                    if recs[i]['kind'] in (1, 3, 4) and not nm.startswith('clo-') and nm not in own and '/' in nm[1:] \
                            and u.get('req') not in vreqs.get(nm, ()):
                        go.setdefault(nm, []).append(i)
                    else:
                        stay.append(i)
                for nm, ix in go.items(): moved_out.setdefault(nm, []).extend(ix)
                if go:
                    if any(not recs[i]['name'].startswith('clo-') for i in stay):
                        u['idxs'] = stay; u['r0'] = stay[0]; u['nr'] = len(stay)
                    else:   # nothing of its own left but closures: they travel with the first moved name
                        moved_out.setdefault(next(iter(go)), []).extend(stay); continue
                # only a FN definition is framed by reach (THE DEFERRED EMIT defers fn roots alone): a value def no V row
                # names — a defprotocol's `<P>--vs-t--<m>` table, a deftype's `--vs-shape` — was analyzed where its form's
                # request emitted it and stays there. MEASURED (the eve family, 2026-11-23): eve.flat.chunk's IHandlePos /
                # IRecordInfo / IMapSource tables went to the `(declare …)` form (the earliest chunk request naming them, via
                # ->Flat*'s lifted closures), ahead of their protocol's atom def: 9 install traps (`@`)
                own = next((i for i in (u.get('idxs') or range(u['r0'], u['r0'] + u['nr'])) if recs[i]['name'] == u['name']), None)
                if u.get('req') not in vreqs.get(u['name'], ()) and isinstance(u.get('req'), int) \
                        and (own is None or recs[own]['kind'] in (1, 3, 4)):
                    # the unit's own definition, framed by reach in a request that did not analyze it
                    tgt = home_req(u['name'], u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr'])))
                    if tgt is not None and tgt in reqsrc and tgt != u['req']:
                        moved_out.setdefault(u['name'], []).extend(u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr'])))
                        continue
                keep_units.append(u)
            result[src] = keep_units
        for nm, ix in sorted(moved_out.items()):
            tgt = home_req(nm, ix)
            if tgt is None or tgt not in reqsrc: tgt = min(wh0.get(i, 1 << 30) for i in ix)
            if tgt not in reqsrc: continue
            src = reqsrc[tgt][0]
            ex = next((u for u in result.get(src, []) if u.get('name') == nm), None)
            if ex is not None:
                ex['idxs'] = sorted(set((ex.get('idxs') or list(range(ex['r0'], ex['r0'] + ex['nr']))) + ix))
                ex['r0'] = ex['idxs'][0]; ex['nr'] = len(ex['idxs'])
            else:
                result.setdefault(src, []).append(dict(name=nm, r0=min(ix), nr=len(ix), idxs=sorted(set(ix)), s=None,
                                                       e=None, deps=None, source=src, req=tgt, seq=1000000, inline=[]))
        # A CLOSURE IS ITS OWN RECORD (`write --forms`, eve's mint): a lifted closure is content-keyed (its cid), and the
        # unit it was framed in is the session's history — the first form that reached it. MEASURED 2026-11-23 (eve's
        # first 60 files, serial against a 4-group split): 282 files differed by where a shared closure was filed. So
        # every closure leaves the unit it was framed in for `_/<cid>`, filed under the EARLIEST request that holds it
        # (request order is the list's order: a split mint's merge keeps the copy of the earliest file across groups)
        # — the earliest request that HOLDS it or NAMES it: the session frames a closure once, at the first framing that
        # reaches it (THE DEFERRED EMIT's order, not the list's), so a later file's framing can hold the only copy while
        # an earlier file's definition names it (MEASURED: clo-00850263c1c55517 held by src/vs/thread.vs serially, by
        # src/java/lang/String.vs in a split group — String.vs names it in both)
        pool = {}; where = {}
        for src, us in result.items():
            for u in us:
                for i in (u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))):
                    where[i] = (u.get('req') if isinstance(u.get('req'), int) else 1 << 30, src)
        # NAMED FIRST: the request that holds a closure is where the session happened to frame it (a pending root another
        # request's leaf reached: MEASURED, clo-02cc14bed7d92ebe framed in clojure/lang/RT.vs's request serially and in
        # Util.vs's in a split group, named by neither — by APersistentMap.vs's __form1 in both). So a closure goes home to
        # the earliest request whose DEFINITION or statement names it; one named only by closures, to theirs; one named by
        # nothing, to where it was framed
        by_def = {}; by_clo = {}
        for j, (rq, src) in where.items():
            jn = recs[j]['name']
            for _, lb in recs[j]['leaves']:
                if lb.startswith(b'clo-'):
                    t = lb.decode('latin1')
                    if t == jn: continue
                    if jn.startswith('clo-'): by_clo.setdefault(t, set()).add(jn)
                    elif t not in by_def or rq < by_def[t][0]: by_def[t] = (rq, src)
        named = {}
        def namer(t, depth=0):
            if t in named: return named[t]
            if t in by_def: named[t] = by_def[t]; return named[t]
            if depth > 12: return None
            best = None
            for c in sorted(by_clo.get(t, ())):
                h = namer(c, depth + 1)
                if h is not None and (best is None or h[0] < best[0]): best = h
            if best is not None: named[t] = best
            return best
        for src, us in result.items():
            for u in us:
                if u.get('held'): continue
                idxs = u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))
                clo = [i for i in idxs if recs[i]['name'].startswith('clo-')]
                if not clo: continue
                for i in clo:
                    nm = recs[i]['name']
                    rq = u.get('req') if isinstance(u.get('req'), int) else 1 << 30
                    home = namer(nm) or (rq, src)
                    key = (home[0], i)
                    if nm not in pool or key < pool[nm][0]:
                        pool[nm] = (key, home[1], i, home[0] if home[0] != 1 << 30 else u.get('req'))
                rest = [i for i in idxs if not recs[i]['name'].startswith('clo-')]
                if rest: u['idxs'] = rest; u['r0'] = rest[0]; u['nr'] = len(rest)
                else: u['drop'] = True
        for src in list(result):
            result[src] = [u for u in result[src] if not u.get('drop')]
        for nm, (_, src, i, rid) in sorted(pool.items()):
            result.setdefault(src, []).append(dict(name=nm, r0=i, nr=1, idxs=[i], s=None, e=None, deps=None, source=src,
                                                   req=rid, seq=0, inline=[]))
    return result, recs, clos

# ── write ──────────────────────────────────────────────────────────────────────────────────────────────────────────
def roles(recs, idxs):
    out = []; seen = {}
    for i in idxs:
        r = recs[i]
        role = ('clo-' + r['name'][4:]) if r['name'].startswith('clo-') else {1: 'fn', 3: 'fn', 4: 'fn', 2: 'value', 0: 'meta'}[r['kind']]
        if role in seen: seen[role] += 1; role = f'{role}.{seen[role]}'
        else: seen[role] = 0
        out.append(role)
    return out

def record_text(name, source, span, mods, drop_hc, inline=(), seq=None):
    offs = {}
    for m in mods: mem_offsets(m['canon'], offs)
    L = ['vs-record 1', f'name {name}', f'source {source}']
    if span is not None: L.append(f'span sha256:{sha(span)} {len(span)}')
    if seq: L.append(f'order {seq}')   # its place among its form's units in the session's run (evestream's order)
    for m in mods:
        extra = f' cid={m["cid"]} capc={m["capc"]} argc={m["argc"]}' if m.get('cid') else ''
        if m.get('arity'): extra += f' arity={m["arity"]}'
        if m.get('rest'): extra += ' rest=1'
        if m.get('fname'): extra += f' fname={m["fname"]}'
        L.append(f'module {m["role"]} {m["role"]}.wasm sha256:{sha(m["canon"])} {len(m["canon"])} kind={m["kind"]}{extra}')
    for m in mods:
        for k, lb in enumerate(m['leaves']): L.append(f'leaf {m["role"]} {k} {qbytes(lb)}')
    # THE TEMPLATE EDGE (model-migration Act 3, U3.2): every template THE INLINER copied into these modules (the session's
    # J rows) — which templates a form saw depends on the order of the forms before it, so the record says which it took;
    # each is a `deps` line too (the stage-3 IR names the call), so its `built/` stamp carries its digest
    for t in sorted(set(inline)): L.append(f'inline {t}')
    if drop_hc: L.append('link drop-hc   # a module calls the interop imports h.c0-2: a pair link keeps the template\'s member')
    L.append(f'layout {layout_family(offs)}')
    return '\n'.join(L) + '\n'

def pos_map(module, leaves):
    """THE MARK'S PLACE BY THE CANONICAL BYTES: a vs.pos mark's offset is into the session's RAW module, where each leaf is
    an i32.const of its address — an address another session gives another LEB width, so the same closure's marks moved
    by a byte between a serial and a split mint (MEASURED 2026-11-23: clo-24a3c0f64b39f142 `417` against `416`, its
    canonical bytes equal). -> f(raw offset) = `b<body>+<offset in the canonical body>` (each leaf site `global.get k`,
    as canonical() writes it), `c+<n>` before the code, `e+<n>` past it"""
    sites = []   # (raw absolute offset of an instruction, body index, its offset in the canonical body)
    addrs = {a: k for k, (a, _) in enumerate(leaves)}
    p = 8; code0 = code1 = None
    while p < len(module):
        sid = module[p]; sz, q = uleb(module, p + 1)
        if sid == 10:
            code0, code1 = q, q + sz
            n, r = uleb(module, q)
            for bi in range(n):
                bsz, r2 = uleb(module, r); body = module[r2:r2 + bsz]
                pre, ins = body_split(body); base = r2 + len(pre); new = len(pre)
                for a, b_, op in walk(ins):
                    sites.append((base + a, bi, new))
                    if op == 0x41:
                        v, _ = sleb(ins, a + 1)
                        if v in addrs: new += 1 + len(enc_u(addrs[v])); continue
                    new += b_ - a
                sites.append((base + len(ins), bi, new))
                r = r2 + bsz
        p = q + sz
    import bisect
    keys = [x[0] for x in sites]
    def f(off):
        if code0 is None or off < code0: return f'c+{off}'
        if off >= code1: return f'e+{off - code1}'
        j = bisect.bisect_right(keys, off) - 1
        if j < 0: return f'c+{off}'
        a, bi, new = sites[j]
        return f'b{bi}+{new + off - a}'
    return f

def rel_pos(pos, form_line, at=None):
    """vs.pos marks, lines made relative to the form's first line (debug only; text); `at` maps a mark's raw offset
    (pos_map)"""
    if pos is None: return None
    b = pos; p = 0; ver, p = uleb(b, p); nf, p = uleb(b, p)
    names = []
    for _ in range(nf): l, p = uleb(b, p); names.append(b[p:p + l].decode('latin1', 'replace')); p += l
    n, p = uleb(b, p); L = [f'vs-pos {ver} relative']   # the file names are the request's, never the record's
    for _ in range(n):
        vals = []
        for _ in range(6): v, p = uleb(b, p); vals.append(v)
        l, p = uleb(b, p); mac = b[p:p + l].decode('latin1', 'replace'); p += l
        off, fl, ln, col, eln, ecol = vals
        if fl == 2 and form_line: ln -= form_line - 1; eln -= form_line - 1
        L.append(f'{at(off) if at else off} {fl} {ln} {col} {eln} {ecol} {mac}'.rstrip())
    return '\n'.join(L) + '\n'

def write_unit(root, u, recs, clos, sdir, srcbytes):
    idxs = u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))
    name = u['name']
    mods = []; poss = []
    span = srcbytes[u['s']:u['e']] if (u['s'] is not None and srcbytes is not None) else None
    form_line = srcbytes[:u['s']].count(b'\n') + 1 if span is not None else None
    raw_mods = [open(os.path.join(sdir, f'm{i}.wasm'), 'rb').read() for i in idxs]
    # ONE COPY OF A CLOSURE: the same lifted closure (its cid) framed again with the same bytes is the same module. How
    # often the session framed it is its history (a pending body reached from several forms): MEASURED 2026-11-23, the
    # serial eve mint wrote clo-019f6e97ddcc703b three times (.1, .2 the same sha256), a split session once
    # — compared CANONICAL (the raw module holds its leaves as i32.const addresses, so two framings of one closure differ
    # raw: MEASURED 2026-11-23, a split session wrote clo-ace59c53e86c727e eleven times, one canonical sha256)
    seen = set(); keep = []
    for i, raw in zip(idxs, raw_mods):
        if recs[i]['name'].startswith('clo-') and raw:
            canon, order, _ = canonical(raw, recs[i]['leaves'])
            lb = dict(recs[i]['leaves'])
            k = (recs[i]['name'], sha(canon), tuple(lb[a] for a in order))
            if k in seen: continue
            seen.add(k)
        keep.append((i, raw))
    idxs = [i for i, _ in keep]; raw_mods = [raw for _, raw in keep]
    if name is None:
        name = '_top/' + sha(b''.join(raw_mods))[:12]   # a form that defines nothing (an ns form, a side effect)
    drop_hc = any(calls_to(m, {'h.c0', 'h.c1', 'h.c2'}) for m in raw_mods if m)
    cidinfo = {c: (a, b) for c, a, b in clos}
    for role, i, raw in zip(roles(recs, idxs), idxs, raw_mods):
        r = recs[i]
        if not raw:   # a 0-byte module (never seen from a session: a stream drophc truncated)
            mods.append(dict(role=role, kind=r['kind'], canon=b'', leaves=[])); continue
        canon, order, pos = canonical(raw, r['leaves'])
        lb = dict(r['leaves']); m = dict(role=role, kind=r['kind'], canon=canon, leaves=[lb[a] for a in order])
        if r['name'].startswith('clo-') and r['name'] in cidinfo:
            m['cid'] = r['name']; m['capc'], m['argc'] = cidinfo[r['name']]
        # THE ARMS: a fn definition's arm count as THE SESSION named it (boot `dump`'s A rows, + 64) — `inst` names it
        # again from the bundle (tag 10), so an installed defn joins its arms and wraps its rest arm as a compiled one does
        if r['kind'] in (1, 3, 4) and i in ARITY:
            m['arity'] = ARITY[i] & 0xffff
            # THE SHAPE (EVE-IN-LANDING-PLAN E4): a single-arity variadic defn (boot `dump`'s A row | 65536, program-runtime
            # rowarity_get) — its stream record is kind 5, so THE LINK packs every direct call of it
            # — only for a single-arity defn: a split defn's name is va:-registered for its REST ARM (0x01"va"+N, which
            # the link knows by its name), so its fixed arms carry the bit too and are NOT rest-shaped (MEASURED, probe
            # image 4e3fed48: (defn f3 ([a] a) ([a & r] r)) wrote 65601 for the [a] arm)
            if ARITY[i] & 0x10000 and not r['name'].startswith('\x01va') and ('\x01va' + r['name']) not in VANAMES:
                m['rest'] = 1
        # THE MODULE'S OWN NAME: a unit's definition record named otherwise than the unit — a statement's defs (a
        # defprotocol's methods, an extend's fns), a defmacro's rest arm (`\x01va<ns>/<name>`) — keeps its name, the one the
        # link resolves its callers by and the loader publishes it under. MEASURED before (at.vs served from eve's records,
        # 2026-11-19): every such module was exported under its unit's name, 2,733 unresolved callees (eve.mem/-load-i32 …)
        if r['kind'] in (1, 2, 3, 4) and not m.get('cid') and r['name'] and r['name'] != name: m['fname'] = esc(r['name'])
        mods.append(m); poss.append((role, rel_pos(pos, form_line, pos_map(raw, r['leaves']))))
    d = def_dir(root, name)
    if os.path.isdir(d):   # rewrite: the modules that went away go
        for f in os.listdir(d):
            if f.endswith('.wasm') or f.endswith('.cwasm'):
                if f.rsplit('.', 1)[0] not in [m['role'] for m in mods]: os.remove(os.path.join(d, f))
    os.makedirs(d, exist_ok=True)
    rp = os.path.join(d, 'record')
    old = open(rp, 'rb').read().decode('latin1') if os.path.exists(rp) else None
    rec = with_minter(record_text(name, u['source'], span, mods, drop_hc, u.get('inline') or (), u.get('seq')), old, MINTER or os.environ.get(MINTER_ENV))
    changed = old is None or record_digest(old) != record_digest(rec)   # a provenance-only change is not a change
    if old != rec: open(rp, 'wb').write(rec.encode('latin1'))
    for m in mods:
        wp = os.path.join(d, m['role'] + '.wasm')
        if not os.path.exists(wp) or open(wp, 'rb').read() != m['canon']:
            open(wp, 'wb').write(m['canon'])   # no .cwasm in git, ever (the layout's rule)
    if u['deps'] is not None:
        open(os.path.join(d, 'deps'), 'w').write(''.join(f'{n}\n' for n in sorted({n for n, g in u['deps']})))
    elif os.path.exists(os.path.join(d, 'deps')): os.remove(os.path.join(d, 'deps'))
    # NO POS UNDER `write --forms` (eve's mint): whether a module carries its vs.pos marks depends on WHEN THE DEFERRED
    # EMIT framed it — in the request that analyzed it, with the request's side table, or later, without — MEASURED
    # 2026-11-23: eve.codec/flat-vec->eve-bytes and clo-8d01a18447cffcbb wrote a pos serially and none in a split group.
    # The pos file is debug text no tool reads (the link takes the modules and the record); the kernel keeping a pending
    # root's marks with it is the fix that would bring it back
    pt = '' if FORMS_WRITE and os.environ.get('RECORDS_FORMS_POS') != '1' else \
        ''.join(f'== {role}\n{p}' for role, p in poss if p)
    pp = os.path.join(d, 'pos')
    if pt: open(pp, 'w').write(pt)
    elif FORMS_WRITE and os.path.exists(pp): os.remove(pp)
    return name, d, changed

def stamp_digest(root, dep, memo=None):
    """the digest a `built/` stamp of definition dep carries (12 hex): its record_digest — and, for a definition of
    vs.macros, the digest of its CLOSURE within vs.macros: every vs.macros definition its `deps` reach (resolve_dep),
    each name with its record_digest, sorted. THE MACRO EDGE's transitivity (model-migration Act 3, U3.1): a form that
    expanded `when` names vs.macros/when-core in its deps (vs.macros/builtin-expander); a helper when-core calls changes
    the expansion without changing when-core's record, and changes this digest, so the form's stamp reads stale. A
    function read of a vs.macros definition takes the same digest (a superset: stale on a helper change, recompiled,
    its output unchanged). None when dep has no record here"""
    memo = {} if memo is None else memo
    if dep in memo: return memo[dep]
    rp = os.path.join(def_dir(root, dep), 'record')
    if not os.path.exists(rp): memo[dep] = None; return None
    if not dep.startswith('vs.macros/'):
        memo[dep] = record_digest(open(rp, 'rb').read())[:12]; return memo[dep]
    seen = {dep}; todo = [dep]
    while todo:
        dp = os.path.join(def_dir(root, todo.pop()), 'deps')
        if not os.path.exists(dp): continue
        for line in open(dp):
            d = resolve_dep(root, line.rstrip('\n'))
            if d is not None and d.startswith('vs.macros/') and d not in seen: seen.add(d); todo.append(d)
    memo[dep] = sha(''.join(f'{n} {record_digest(open(os.path.join(def_dir(root, n), "record"), "rb").read())}\n'
                            for n in sorted(seen)).encode())[:12]
    return memo[dep]

def stamp_all(root, names):
    """the built/ stamps of the given definitions: one empty file per kept dependency that has a record here"""
    memo = {}
    for name in names:
        d = def_dir(root, name); dp = os.path.join(d, 'deps')
        bd = os.path.join(d, 'built')
        want = set()
        if os.path.exists(dp):
            for line in open(dp):
                dep = resolve_dep(root, line.rstrip('\n'))
                if dep is None: continue
                dig = stamp_digest(root, dep, memo)
                if dig is not None: want.add(f'{esc(dep)}@{dig}')
        have = set(os.listdir(bd)) if os.path.isdir(bd) else set()
        for f in have - want:
            # a stamp whose dependency's record is GONE stays — a tombstone `check` reports `(deleted)` until the
            # dependent is recompiled or its deps no longer name it; only a stamp superseded by a new one goes
            dep = unesc(f.rsplit('@', 1)[0])
            if os.path.exists(os.path.join(dp)) and dep in {l.rstrip('\n') for l in open(dp)} and \
               not os.path.exists(os.path.join(def_dir(root, dep), 'record')):
                continue
            os.remove(os.path.join(bd, f))
        if want: os.makedirs(bd, exist_ok=True)
        for f in want - have: open(os.path.join(bd, f), 'w').close()
        if os.path.isdir(bd) and not os.listdir(bd): os.rmdir(bd)

def all_defs(root):
    out = []
    for ns in sorted(os.listdir(root)):
        nd = os.path.join(root, ns)
        if not os.path.isdir(nd) or ns.startswith('.'): continue
        for n in sorted(os.listdir(nd)):
            if os.path.exists(os.path.join(nd, n, 'record')): out.append((unesc(ns), unesc(n), os.path.join(nd, n)))
    return out

def read_record(d):
    r = dict(mods=[], leaves={}, link=None, span=None)
    for line in open(os.path.join(d, 'record'), encoding='latin1'):
        f = line.rstrip('\n').split(' ')
        if f[0] == 'name': r['name'] = line.rstrip('\n')[5:]
        elif f[0] == 'source': r['source'] = f[1]
        elif f[0] == 'span': r['span'] = f[1]
        elif f[0] == 'order': r['order'] = int(f[1])
        elif f[0] == 'module':
            m = dict(role=f[1], file=f[2], digest=f[3], bytes=int(f[4]))
            for kv in f[5:]:
                k, v = kv.split('='); m[k] = int(v) if k in ('kind', 'capc', 'argc', 'arity', 'rest') else v
            r['mods'].append(m)
        elif f[0] == 'leaf':
            role, k = f[1], int(f[2]); r['leaves'].setdefault(role, []).append(unq(line.rstrip('\n').split(' ', 3)[3]))
        # a record's link KIND is its first `link` line; a kernel context record's DATA lines (`link ground` / `guard` /
        # `leg` / `roster`, and a defn record's `link export`: A-RECORDS) follow it and are collected beside it
        elif f[0] == 'link':
            if r['link'] is None: r['link'] = f[1]
            else: r.setdefault('links', []).append(line.rstrip('\n').split('  # ', 1)[0].rstrip().split(' ')[1:])
        elif f[0] == 'inline': r.setdefault('inline', []).append(f[1])
        elif f[0] == 'layout': r['layout'] = line.rstrip('\n')[7:]
        elif f[0] == 'minter': r['minter'] = parse_minter(line)
    return r

MINTER = None   # `write --minter=<sha>` (else VS_RECORDS_MINTER)

VANAMES = set()   # the dump's rest-arm records' names (0x01"va"+N): N is a split defn
ARITY = {}   # record index -> its arm count + 64, from the session's A rows (cmd_write)

def cmd_write(sdir, out, root, pairs):
    """--only=@<names file>: write the named definitions and those the root already holds (a slice of a source).
    --forms: THE SESSION's per-form harvest — each mapped request is one form of its source (its text in <file>), every
    request is written (not only each source's latest), and no definition is deleted (a form-scoped write)"""
    reqsrc = {}; only = None; forms = False
    for p in pairs:
        if p.startswith('--only=@'): only = {l.strip() for l in open(p[8:]) if l.strip()}; continue
        if p == '--forms': forms = True; global FORMS_WRITE; FORMS_WRITE = True; continue
        if p.startswith('--minter='): global MINTER; MINTER = p[9:]; continue
        rid, v = p.split('=', 1); src, _, sf = v.partition(':')
        reqsrc[int(rid)] = (src, sf or os.path.basename(src))
    home_of = {}   # each definition the root holds: (its source, its span digest, its order)
    for _, _, d in (all_defs(root) if os.path.isdir(root) else []):
        r = read_record(d)
        if 'name' in r: home_of[r['name']] = (r.get('source'), r.get('span'), r.get('order'))
    held = set(home_of)
    snap = snapshot(root)   # the tree before this write: mark_divergence reads it
    units, recs, clos = units_of(sdir, out, reqsrc, every=forms)
    ARITY.clear(); ARITY.update({int(f[2]): int(f[3]) for f in parse_rows(out) if f[0] == 'A'})   # count + 64, | 65536 rest
    VANAMES.clear(); VANAMES.update(r['name'] for r in recs if r['name'].startswith('\x01va'))
    # a split defn's REST ARM is the definition's, not the session's: a sliced emit frames it in ONE session while every
    # session holds the defn's fixed arms (a reach-framed arity is in all), and a session without the rest arm wrote them
    # rest-shaped — MEASURED (eve 1-75, 4 slices): vs.interop/invoke's and construct's five fixed arms `rest=1` from the
    # slice whose copy the merge kept. RECORDS_VANAMES names a file of the rest-arm names every session dumped
    # (toolchain/eve-mint-par writes it), one a line, added here
    if os.environ.get('RECORDS_VANAMES'):
        VANAMES.update(l.rstrip('\n') for l in open(os.environ['RECORDS_VANAMES'], encoding='latin1') if l.strip())
    for _, (s_, _) in reqsrc.items():
        if s_ not in STMT_NS:
            sp = os.path.join(VSDIR, s_)
            mm = re.search(rb'\(ns\s+([^\s()\[\]{}]+)', open(sp, 'rb').read()) if os.path.exists(sp) else None
            STMT_NS[s_] = mm.group(1).decode('latin1') if mm else os.path.splitext(os.path.basename(s_))[0]
    written = []; changed = []
    repo_vs = VSDIR
    reqbytes = {rid: open(os.path.join(sdir, sf), 'rb').read() for rid, (_, sf) in reqsrc.items()
                if os.path.exists(os.path.join(sdir, sf))}
    # A RECOMPILED CALLER GOES HOME. Editing a form others are built against (an emitter arm, an inlined template)
    # recompiles each of those definitions INSIDE THE EDITED FILE'S REQUEST, and their records carry no K or V row, so
    # units_of files them under that request's source, spanless. MEASURED before (2026-11-20, a harvest of core.vs +
    # jit_wasm.vs at valuescript a1fd36929 into a copy of its records, w6k-emit-veckey-int edited): six vs.core
    # definitions (rt-scan16, char-count, -host-method-call-3..6) were written `source src/vs/jit_wasm.vs` with no span —
    # the cohost-parfuse handoff's "32 vs.core records rewritten as analyzer.vs's with no span", the same shape. A unit
    # whose name the root holds under ANOTHER source is written there: to that source's request (harvest maps every
    # closure file), with the span the root records found again in that source's text by its digest (the caller's text
    # did not change, only its build) and its recorded order. A unit that cannot go home is refused, never misfiled.
    reqof = {}
    for rid, (s_, _) in sorted(reqsrc.items()): reqof[s_] = rid   # each source's latest request
    for src in list(units):
        stay = []
        for u in units[src]:
            h = home_of.get(u.get('name')) if u.get('name') else None
            if h is None or h[0] is None or h[0] == src or u.get('held'):
                stay.append(u); continue
            hsrc, hspan, horder = h
            hreq = reqof.get(hsrc); t = reqbytes.get(hreq) if hreq is not None else None; se = None
            if t is not None and hspan and hspan.startswith('sha256:'):
                want, p = hspan[7:], 0
                for f in split_forms(t):
                    p = t.find(f, p)
                    if sha(f) == want: se = (p, p + len(f)); break
                    p += len(f)
            if se is None:
                print(f'RECORDS-REFUSED {u["name"]}: built in {src}\'s request, its home {hsrc} '
                      f'{"is not mapped in this write" if hreq is None else "holds no form of its recorded span"} — not written')
                continue
            u = dict(u, source=hsrc, req=hreq, s=se[0], e=se[1])
            if horder is not None: u['seq'] = horder
            units[hsrc] = [x for x in units.get(hsrc, []) if x.get('name') != u['name']] + [u]
            print(f'RECORDS-REHOMED {u["name"]}: built in {src}\'s request, written to {hsrc} with its recorded span')
        units[src] = stay
    skipped = []
    for src, us in units.items():
        produced = set()
        if forms: stmt_form_spans(src, us, reqsrc, reqbytes)
        else: stmt_named(src, us, recs, reqbytes)
        for u in us:
            srcbytes = reqbytes.get(u.get('req'))
            if u['name'] is None:
                idxs = u.get('idxs') or list(range(u['r0'], u['r0'] + u['nr']))
                skipped.append((src, len(idxs), sorted({recs[i]['kind'] for i in idxs}))); continue
            if only is not None and u['name'] not in only and u['name'] not in held:
                produced.add(u['name']); continue
            if u.get('held'):     # a C row over an installed entry: produced (never deleted), its record left as it stands
                produced.add(u['name']); continue
            name, d, ch = write_unit(root, u, recs, clos, sdir, srcbytes)
            produced.add(name); written.append(name)
            if ch: changed.append(name)
        # a DELETED definition: a record of this source the session did not produce from it (a whole-file write only)
        for ns, n, d in ([] if forms else all_defs(root)):
            nm = (ns + '/' + n) if ns != '_' else n
            if nm not in produced and read_record(d).get('source') == src:
                shutil.rmtree(d); print(f'RECORDS-DELETED {nm}')
    marked = mark_divergence(root, snap, changed, MINTER or os.environ.get(MINTER_ENV))
    print(f'RECORDS-WRITE: units {len(written)} · records changed {len(changed)} · diverged {len(marked)}')
    for n in marked: print(f'RECORDS-DIVERGED {n}: span and dependencies unchanged, output changed — the emitters differ')
    for n in changed: print(f'RECORDS-CHANGED {n}')
    for src, nr, kinds in skipped:
        print(f'RECORDS-SKIPPED {src}: an unnamed unit of {nr} records, kinds {kinds} — no directory (the layout\'s rule)')

# THE COMPILER'S THIRTEEN: the corpus before eve joined it (EVE-IN-LANDING-PLAN E3). Their top-level forms are all
# definitions, and their ns forms stay unrecorded as they always were (no record of theirs changes); every other source
# of the corpus — eve's closure: its .cljc, its adapters, the java.* / clojure.* class files and vs.* libraries it
# requires — has statements (extend-type, register-…! calls, its ns form's load mark), and they are records
COMPILER_CORPUS = ('src/vs/reader.vs', 'src/vs/ir.vs', 'src/vs/analyzer_scope.vs', 'src/vs/macros.vs',
                   'src/vs/analyzer.vs', 'src/vs/core.vs', 'src/vs/jit/wasm_numtype.vs',
                   'src/vs/jit/wasm_builder.vs', 'src/vs/jit_wasm.vs', 'src/vs/jit/runtime_abi.vs',
                   'src/vs/compiler_utils.vs', 'src/vs/wasm/backend.vs', 'src/vs/wasm/encode.vs')

def statement_name(ns, j, k):
    """the record of the k-th statement (from 0) of a source's j-th top-level form: `<ns>/__form<j>`, then `<ns>/__form<j>.<k>`"""
    return f'{ns}/__form{j}' + (f'.{k}' if k else '')

def stmt_form_spans(src, us, reqsrc, reqbytes):
    """`write --forms` (one request a source form, its text the request's file): a unit with no K-row span — a statement,
    or a definition the session gave no K row — takes its request's whole text, which IS its source form (linkstream
    matches it by digest); a statement is named `<ns>/__form<j>`, j the source form index the request file's name
    carries (`…_f<j>_…`, toolchain/eve-mint). Exact, with no form-number calibration (stmt_named's, for whole-file
    requests, cannot be: the session unrolls a top-level `do` and reads a reader conditional away).
    ONE FORM, SEVERAL STATEMENTS: a macro's `(do (defn …) (register-…! …) (defn …) (register-…! …))` is unrolled, so each
    statement between two definitions is its own unit. The first is `__form<j>`, those after it `__form<j>.1`, `.2` … in
    the order they ran (statement_name). MEASURED before (2026-12-25, the tree of pair 7e9b17a4afec7c58): all took one
    name, each write replaced the last, and only a form's last statement had a record: eve.map/__form98 held
    register-coll-writer! alone, so eve's map, vector, set and list had no reader, disposer or builder in any program
    (`mmap-atom: unknown root value type-id 237` at the first deref of an atom holding a map)"""
    if src in COMPILER_CORPUS: return
    nth = {}   # request -> the statements named so far
    mine = [rid for rid, (s_, _) in reqsrc.items() if s_ == src and rid in reqbytes]
    whole = {sha(reqbytes[rid]): rid for rid in mine}
    for u in us:
        if u.get('s') is not None and not u.get('held'):
            # a K-row span cut from the wrong request: MEASURED (eve's closure, 34 of 3,028) a definition's K row
            # attributed to the request AFTER the one that compiled its form, so its span was that request's first
            # bytes. The span is re-attributed to the request whose whole text it is — the one request file of this
            # source naming the definition at that length — else left as it is (linkstream then refuses it)
            rb = reqbytes.get(u.get('req'))
            if rb is not None and sha(rb[u['s']:u['e']]) not in whole:
                short = u['name'].rsplit('/', 1)[-1].encode('latin1') if u['name'] else None
                n = u['e'] - u['s']
                prev = u.get('req') - 1 if isinstance(u.get('req'), int) else None
                if prev in reqbytes and len(reqbytes[prev]) == n and short and short in reqbytes[prev]:
                    cands = [prev]   # the request before — across a source boundary too (a file's LAST form)
                else:
                    cands = [rid for rid in mine if len(reqbytes[rid]) == n and short and short in reqbytes[rid]]
                if len(cands) == 1:
                    u['req'] = cands[0]; u['s'] = 0; u['e'] = n; u['source'] = reqsrc[cands[0]][0]
            continue
        if u.get('held'): continue
        rb = reqbytes.get(u.get('req'))
        if rb is None: continue
        sf = reqsrc.get(u.get('req'), (None, ''))[1]
        m = re.search(r'_f(\d+)_', sf)
        if u['name'] is None:
            if not m: continue
            k = nth.get(u['req'], 0); nth[u['req']] = k + 1
            u['name'] = statement_name(STMT_NS.get(src, os.path.splitext(os.path.basename(src))[0]), int(m.group(1)), k)
        u['s'] = 0; u['e'] = len(rb)

STMT_NS = {}
FORMS_WRITE = False   # cmd_write --forms: write_unit writes no pos (its note)   # source -> its ns name, filled by cmd_write from the source file (stmt_form_spans names statements in it)

def stmt_named(src, us, recs, reqbytes):
    """THE STATEMENT'S DIRECTORY (EVE-IN-LANDING-PLAN E3): a top-level form of a corpus file outside the compiler's thirteen that defines nothing
    — `extend-type`, a type macro's registration, `(register-…! …)`, its `ns` — is a unit with no def name, which `write`
    gave no directory, so vendored eve lost its type and protocol wiring. Such a unit is named `<ns>/__form<i>` (i: its
    position among the source's top-level forms, split_forms) and given that form's span, so `linkstream` (which orders
    a source's records by their form's position and refuses a record whose span matches no form) places it in source
    order. The session numbers forms by request; the offset to split_forms' index is read off the named units, whose
    K rows carry their byte span — every one must agree, else the statements are left unnamed (skipped, as before)."""
    if src in COMPILER_CORPUS: return
    # every unit with no span: a statement (no name), and a definition THE SESSION gave no K row (under THE MACROS
    # POSTURE a K row is the cacheable def head's; MEASURED: 669 of eve's records were written spanless, and linkstream
    # refused them — `span matches no form of the current source`)
    todo = [u for u in us if u.get('s') is None and not u.get('held')]
    if not todo: return
    srcbytes = next((reqbytes.get(u.get('req')) for u in us if reqbytes.get(u.get('req')) is not None), None)
    if srcbytes is None: return
    forms = split_forms(srcbytes)
    starts = []; p = 0
    for f in forms:
        p = srcbytes.find(f, p); starts.append(p); p += len(f)
    by_start = {s: j for j, s in enumerate(starts)}
    deltas = {recs[u['r0']]['form'] - by_start[u['s']] for u in us
              if u['name'] is not None and u.get('s') is not None and u['s'] in by_start}
    if not deltas:   # no unit with a K-row span: the request's first form is the source's first
        deltas = {min(recs[u['r0']]['form'] for u in us)}
    if len(deltas) != 1:
        print(f'RECORDS-STATEMENTS {src}: the form offset is not one value ({sorted(deltas)}) — statements left unnamed')
        return
    delta = deltas.pop()
    m = re.search(rb'\(ns\s+([^\s()\[\]{}]+)', srcbytes)
    ns = m.group(1).decode('latin1') if m else os.path.splitext(os.path.basename(src))[0]
    for u in todo:
        j = recs[u['r0']]['form'] - delta
        if not 0 <= j < len(forms): continue
        if u['name'] is not None:
            # a definition takes the form only when that form's text names it: a misnumbered form would otherwise
            # give it another form's (real) span, which linkstream cannot tell from its own
            short = u['name'].rsplit('/', 1)[-1].encode('latin1')
            if short not in forms[j]:
                print(f'RECORDS-STATEMENTS {src}: {u["name"]} is not named by form {j} — left without a span')
                continue
        else:
            u['name'] = f'{ns}/__form{j}'
        u['s'] = starts[j]; u['e'] = starts[j] + len(forms[j])

def cmd_stamps(root):
    """the final pass: every definition's built/ stamps against the whole tree's current records"""
    names = [read_record(d)['name'] for _, _, d in all_defs(root)]
    stamp_all(root, names)
    n = 0
    for _, _, d in all_defs(root):
        bd = os.path.join(d, 'built')
        if os.path.isdir(bd): n += len(os.listdir(bd))
    print(f'RECORDS-STAMPS: {n} stamps over {len(names)} definitions')

# ── bundle / stream / keepset ──────────────────────────────────────────────────────────────────────────────────────
def mod_kind(m):
    """a module's kind in a stream or bundle — its record's: a rest def (rest=1) rides the bundle's tag 10 (the arm count
    | 65536), which `inst` reads to register its va: shape for the session's callers. Never kind 5: the link cannot
    tell a caller that packs from one that does not, and shaping every call packed eve's own calls twice"""
    return m['kind']

def mod_name(m, r):
    """the name a module is linked and installed under: a lifted closure's cid; a definition's own name (`fname=`, when
    the session's record named it otherwise than the unit — a statement's defs, `\x01va<ns>/<name>` a rest arm's);
    else the unit's name for a definition module, none for a statement's"""
    if m.get('cid'): return m['cid']
    if m.get('fname'): return unesc(m['fname'])
    return r['name'] if m.get('kind') in (1, 2, 3, 4) else ''

def def_modules(d, r):
    out = []
    for m in r['mods']:
        canon = open(os.path.join(d, m['file']), 'rb').read()
        lv = r['leaves'].get(m['role'], [])
        mod, sites = session_form(canon, len(lv)) if canon else (b'', [])
        out.append((m, mod, lv, sites))
    return out

def order_defs(root, names):
    """deps first (the cache entries then hold every dependency installed before them), ties by name"""
    deps = {}
    for n in names:
        dp = os.path.join(def_dir(root, n), 'deps')
        deps[n] = [l.rstrip('\n') for l in open(dp)] if os.path.exists(dp) else []
    out = []; state = {}
    def visit(n):
        if state.get(n) == 2: return
        if state.get(n) == 1: return          # a cycle: its first member goes first
        state[n] = 1
        for x in sorted(deps.get(n, [])):
            if x in deps: visit(x)
        state[n] = 2; out.append(n)
    for n in sorted(names): visit(n)
    return out

def template_names(root):
    """THE TEMPLATE INPUT (model-migration U2.2, FAST PATH step 4 (b)): the definitions some record of the tree inlines —
    its `inline` lines, THE INLINER's own evidence that the name is a template (program-runtime $il_root stored it)"""
    t = set()
    for _, _, d in all_defs(root):
        rp = os.path.join(d, 'record')
        for line in open(rp, encoding='latin1'):
            if line.startswith('inline '): t.add(line.rstrip('\n').split(' ', 1)[1])
    return t

def cmd_bundle(root, outp, names, templates=False, keep_order=False, keep_drophc=False):
    """templates: after a definition's cache entry (tag 8), tag 9 · namelen · name when the tree inlines it, so THE
    SESSION's cache hit on its source stores its template (boot.vs ses_tmpl); only for a builder whose boot reads tag 9
    (session-start.py asks its .names sidecar for program/iltmpl — an older boot answers an unknown tag with an E row)"""
    b = bytearray(b'VSRB\x01'); nrec = nleaf = 0; nent = 0; ntpl = 0; lf = []
    defat = {}; preg = []   # a name -> its LAST defining module (the one boot.vs ses_sup keeps) · ptab-reg statements
    tset = template_names(root) if templates else set()
    for form, n in enumerate(names if keep_order else order_defs(root, names)):
        d = def_dir(root, n); r = read_record(d)
        # the template's member serves a compiler record that calls the interop imports (drophc.vs's rule) — never eve's
        # (keep_drophc: a library's records the template does not carry; MEASURED before: eve's bundle without them left
        # at.vs's session link 172 unresolved callees and a missing closure)
        if r['link'] == 'drop-hc' and not keep_drophc: continue
        mods = def_modules(d, r)
        # THE INSTALL BUNDLE (keep_drophc: eve's, run by the ABI loader): a fn module without invoke.d0-d3 (the link
        # flavor) gets no row there, its Var never publishes and every by-name call throws its name (vs-embed
        # table_fill; backend.vs invoke-defns). Refused here, loudly, instead of 547 silent install traps (2026-11-23)
        if keep_drophc:
            lf += [mod_name(m, r) or r['name'] for m, mod, _, _ in mods if mod_kind(m) in (1, 5) and b'invoke.d0' not in mod]
        for m, mod, lv, sites in mods:
            nm = mod_name(m, r).encode('latin1')
            b += enc_u(1) + enc_u(form) + enc_u(mod_kind(m)) + enc_u(len(nm)) + nm + enc_u(len(lv))
            for leaf, ss in zip(lv, sites):
                b += enc_u(len(leaf)) + leaf + enc_u(len(ss)) + b''.join(enc_u(o) for o in ss)
            b += enc_u(len(mod)) + mod; nrec += 1; nleaf += len(lv)
            if mod_kind(m) in (1, 2, 3, 4) and mod_name(m, r): defat[mod_name(m, r)] = nrec
            elif mod_kind(m) == 0 and lv and b'vs.core/prog-h-ptab-reg!' in lv: preg.append((nrec, lv[0].decode('latin1')))
            if m.get('arity'): b += enc_u(10) + enc_u(m['arity'] | (0x10000 if m.get('rest') else 0))   # THE ARMS: the arm count (+ 64), | 65536 a rest def; boot ses_install's tag 10
        for m, _, _, _ in mods:
            if m.get('cid'):
                c = m['cid'].encode('latin1'); b += enc_u(2) + enc_u(len(c)) + c + enc_u(m['capc']) + enc_u(m['argc'])
        # EVERY RECORD WITH A SPAN IS A CACHE ENTRY, its deps its `deps` file's lines — none when it has none: a late body
        # (THE DEFERRED EMIT framed it, `order 1000000`; the session wrote it no Y rows, so no `deps` and no stamps) is an
        # entry with no dependencies. MEASURED 2026-11-24 (2f30959e44, a harvest of core.vs with no edit): its modules were
        # installed with no entry, THE SESSION recompiled all 16 such forms, write filed the installed copy beside the new
        # one (`fn` + `fn.1`, the order line gone, `diverged=`) and check read 431 STALE
        dp = os.path.join(d, 'deps')
        if r['span'] is not None:
            span = source_span(r)
            if span is not None:
                deps = [l.rstrip('\n') for l in open(dp)] if os.path.exists(dp) else []
                nm = r['name'].encode('latin1')
                b += enc_u(8) + enc_u(len(nm)) + nm + enc_u(len(span)) + span + enc_u(len(mods)) + enc_u(len(deps))
                for dep in deps: x = dep.encode('latin1'); b += enc_u(len(x)) + x
                nent += 1
                if r['name'] in tset: b += enc_u(9) + enc_u(len(nm)) + nm; ntpl += 1
    # A PROTOCOL TABLE REGISTERED AHEAD OF ITS PROTOCOL (eve's install bundle): the statement swaps an unbound protocol
    # and throws at `inst` — refused here, loudly (2026-11-23: 9 of 131 in the eve family, records.py write's reach rule)
    late = [(k, p) for k, p in preg if defat.get(p, 1 << 30) > k]
    if keep_drophc and late:
        raise SystemExit(f'RECORDS-BUNDLE: {len(late)} protocol-table registrations ahead of their protocol\'s def (first '
                         f'{late[0][1]}, module {late[0][0]}) — records.py write filed them under an earlier form')
    if lf:
        raise SystemExit(f'RECORDS-BUNDLE: {len(lf)} link-flavored fn modules (first {lf[0]}) — re-mint their sources with '
                         'toolchain/eve-mint (loader flavor: invoke.d0-d3)')
    b += enc_u(0)
    open(outp, 'wb').write(b)
    print(f'RECORDS-BUNDLE: {outp} {len(b)} B · records {nrec} · leaves {nleaf} · entries {nent}'
          + (f' · templates {ntpl}' if templates else ''))

_SPANS = {}
def source_span(r):
    """the definition's source text by its digest, found in its source file (the cache's key is the text)"""
    src = os.path.join(VSDIR, r['source'])
    if not os.path.exists(src): return None
    if src not in _SPANS:
        t = open(src, 'rb').read(); _SPANS[src] = {sha(x): x for x in split_forms(t)}
    return _SPANS[src].get(r['span'].split(':', 1)[1])

def split_forms(t):
    """top-level form spans of a source (THE SESSION's ses_scan rules, simplified: comments, strings, chars, brackets)"""
    out = []; i = 0; n = len(t); depth = 0; start = None
    while i < n:
        c = t[i]
        if c == 0x3b and depth == 0 and start is None:
            while i < n and t[i] != 0x0a: i += 1
            continue
        if c == 0x3b:
            while i < n and t[i] != 0x0a: i += 1
            continue
        if c == 0x22:
            if start is None: start = i
            i += 1
            while i < n and t[i] != 0x22: i += 2 if t[i] == 0x5c else 1
            i += 1
            if depth == 0: out.append(t[start:i]); start = None
            continue
        if c == 0x5c:
            if start is None: start = i
            i += 2
            while i < n and (chr(t[i]).isalnum()): i += 1
            if depth == 0: out.append(t[start:i]); start = None
            continue
        if c in b'([{':
            if start is None: start = i
            depth += 1; i += 1; continue
        if c in b')]}':
            depth -= 1; i += 1
            if depth == 0 and start is not None: out.append(t[start:i]); start = None
            continue
        if chr(c).isspace() or c == 0x2c:
            if depth == 0 and start is not None: out.append(t[start:i]); start = None
            i += 1; continue
        if start is None: start = i
        i += 1
    if start is not None: out.append(t[start:])
    return out

def cmd_stream(root, outd, names, extra_session=None):
    """a program link's input: run 0 the records of the named definitions (THE PAIR's stream, leaves at their
    placeholders, modules r0/m<k>.wasm), run 1 — after them, as a program's own forms follow what it requires — the
    records of a session's dump when one is given (r1/), and all.rec the runs' streams in order (THE LINK's `program`)"""
    os.makedirs(os.path.join(outd, 'r0'), exist_ok=True)
    rec = bytearray(); k = 0; clos = []; form = -1
    for form, n in enumerate(order_defs(root, names)):
        d = def_dir(root, n); r = read_record(d)
        if r['link'] == 'drop-hc': continue
        for m, mod, lv, sites in def_modules(d, r):
            nm = mod_name(m, r).encode('latin1')
            rec += enc_u(1) + enc_u(form) + enc_u(mod_kind(m)) + enc_u(len(nm)) + nm + enc_u(len(lv))
            for g, leaf in enumerate(lv): rec += enc_u(PLACEHOLDER + 8 * g) + enc_u(len(leaf)) + leaf
            rec += enc_u(len(mod))
            open(os.path.join(outd, 'r0', f'm{k}.wasm'), 'wb').write(mod); k += 1
            if m.get('cid'): clos.append((m['cid'], m['capc'], m['argc']))
    rec += enc_u(2) + enc_u(len(clos))
    for cid, a, c in clos: x = cid.encode('latin1'); rec += enc_u(len(x)) + x + enc_u(a) + enc_u(c)
    rec += enc_u(0)
    open(os.path.join(outd, 'r0', 'p.rec'), 'wb').write(rec)
    allrec = bytes(rec); nprog = 0
    if extra_session:
        os.makedirs(os.path.join(outd, 'r1'), exist_ok=True)
        recs, sclos = parse_prec(open(os.path.join(extra_session, 'p.rec'), 'rb').read())
        r1 = bytearray()
        for i, r in enumerate(recs):
            nm = r['name'].encode('latin1')
            r1 += enc_u(1) + enc_u(form + 1 + r['form']) + enc_u(r['kind']) + enc_u(len(nm)) + nm + enc_u(len(r['leaves']))
            for a, lb in r['leaves']: r1 += enc_u(a) + enc_u(len(lb)) + lb
            r1 += enc_u(r['modlen'])
            shutil.copy(os.path.join(extra_session, f'm{i}.wasm'), os.path.join(outd, 'r1', f'm{i}.wasm')); nprog += 1
        r1 += enc_u(2) + enc_u(len(sclos))
        for cid, a, c in sclos: x = cid.encode('latin1'); r1 += enc_u(len(x)) + x + enc_u(a) + enc_u(c)
        r1 += enc_u(0)
        open(os.path.join(outd, 'r1', 'p.rec'), 'wb').write(r1); allrec += bytes(r1)
    open(os.path.join(outd, 'all.rec'), 'wb').write(allrec)
    print(f'RECORDS-STREAM: {outd} · run 0 {k} records · run 1 (the program) {nprog} · closures {len(clos)} · {len(allrec)} B')

CORPUS_ORDER = ['src/vs/reader.vs', 'src/vs/ir.vs', 'src/vs/analyzer_scope.vs', 'src/vs/macros.vs',
                'src/vs/analyzer.vs', 'src/vs/core.vs', 'src/vs/jit/wasm_numtype.vs',
                'src/vs/jit/wasm_builder.vs', 'src/vs/jit_wasm.vs', 'src/vs/jit/runtime_abi.vs',
                'src/vs/compiler_utils.vs', 'src/vs/wasm/backend.vs', 'src/vs/wasm/encode.vs']
    # the corpus order (the chain's ORDER / CORPUS order, kept here as CORPUS_ORDER): the order the
    # builder linkstream carries the files' runs in
# eve's closure (EVE-IN-LANDING-PLAN E3/E4): the vendored eve's sources, in the CLI's composition order
# (toolchain/eve-closure.txt). Their records are PROGRAM code (minted through THE SESSION), linked into a program that
# requires eve as its run 0 — never into the builder: a namespace the builder carries runs as a compiler MEMBER on the
# builder's own core, where ordinary Clojure trips (vs.compiler-utils's ns doc). MEASURED (landing of 2d3bf45cc): with
# eve in the builder's stream the link succeeded and the builder's own start tripped `RUN-TRIP form 13
# vs.core/strict-equal?` (a variadic call, run as a member) at java.util.TimeZone's register-class! statement.
EVE_ORDER = [l.strip() for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'eve-closure.txt'))
             if l.strip()]

# the kernel ports whose defns are records (THE FOLD, U4.4-S1): vs.wasm.encode writes their bodies, kernel-records records
# them (`link kernel` / `link kernel-context`), kernel-assemble builds the port module the cut takes. A port is one of
# them by its records' link kind, not by a list (U4.4-S2)
KERNEL_LINKS = ('kernel', 'kernel-context')
# A kernel record's DATA lines (A-RECORDS, 2026-10-31), after its kind line, each written by toolchain/kernel-records from
# its port's source: a defn record's `link export "<x>"` (its `{:export …}`); program_runtime's context record's
# `link ground <leg> <name> <target> [guard]` in table order (the dispatcher arms and the link's ground rows; guard: a
# number = the receiver spec {pos:[n], str:[n]} · a named guard · `pos=0,nil=1+2` the terms in order), `link guard <name>
# <spec>`, `link leg <wire> <name>` / `link leg <wire> <n> byname|direct` (from program_runtime.vs's `ground-rows`,
# `ground-guards`, `leg-names`; a row's `why` is the line's `  # ` comment); vars' context record's `link roster <name>
# [band]` with `roster-source <path> sha256:<digest>` for the files the roster is derived from (core_vars.vs, intern.vs),
# held here like a span. toolchain/kernel-tables-compare held them to the tables they replaced (gate green 15:34 ET; retired with ground.json and leg-names.json by (A)(ii)).

_KSTARTS = {}
def kernel_span_ok(d, r):
    """a kernel defn record's span digest is the bytes of its `(wasm/defn[-] <name>` form in its port as the tree holds it
    now (the port's defn starts indexed by name once per source)"""
    srcp = os.path.join(VSDIR, r['source'])
    if srcp not in _KSTARTS:
        try: src = open(srcp, 'rb').read()
        except OSError: return False
        idx = {}
        for m in re.finditer(rb'\(wasm/defn-? ([^\s()\[\]{}]+)', src): idx.setdefault(m.group(1).decode('latin1'), []).append(m.start())
        _KSTARTS[srcp] = (src, idx)
    src, idx = _KSTARTS[srcp]
    want = r['span'].split(':', 1)[1]
    n = next(int(l.split()[2]) for l in open(os.path.join(d, 'record'), encoding='latin1') if l.startswith('span '))
    return any(sha(src[i:i + n]) == want for i in idx.get(r['name'].split('/', 1)[1], []))

def kernel_port_ok(d, r):
    """a kernel context record's `port sha256:` line is its port's current bytes (no line: unverified, so not ok)"""
    want = next((l.split()[1].split(':', 1)[1] for l in open(os.path.join(d, 'record'), encoding='latin1') if l.startswith('port ')), None)
    try: return want is not None and sha(open(os.path.join(VSDIR, r['source']), 'rb').read()) == want
    except OSError: return False

def kernel_context_ok(d, r):
    """a kernel context record's `context` text is the one its span digest names"""
    p = os.path.join(d, 'context')
    return os.path.exists(p) and sha(open(p, 'rb').read()) == r['span'].split(':', 1)[1]

def kernel_sources_ok(d):
    """a kernel context record's `roster-source <path> sha256:<digest>` lines (the files its `link roster` lines are
    derived from, A-RECORDS) name those files' current bytes -> the paths that changed"""
    bad = []
    for l in open(os.path.join(d, 'record'), encoding='latin1'):
        if l.startswith('roster-source '):
            _, path, dg = l.split()
            try: ok = sha(open(os.path.join(VSDIR, path), 'rb').read()) == dg.split(':', 1)[1]
            except OSError: ok = False
            if not ok: bad.append(path)
    return bad

def cmd_linkstream(root, outd):
    """THE BUILDER LINK's stream from the tree alone, in merge2's layout (see the header): the producing
    build's corpus input. A definition whose span matches no form of the CURRENT source is a stale record
    (minted from another vintage of its file): the verb refuses rather than link it — re-mint that file
    through a session and `write` first. That refusal is the tree's freshness gate at stream time."""
    os.makedirs(outd, exist_ok=True)
    by_src = {}; kern = {}
    for _, _, d in all_defs(root):
        r = read_record(d)
        # THE FOLD (U4.4-S1, plan (B)): a kernel port's records are placed by the bake (toolchain/kernel-assemble builds
        # the port module from them), not by the pair link — they are no part of the link's stream
        if r['link'] in KERNEL_LINKS: kern[r['source']] = kern.get(r['source'], 0) + 1; continue
        by_src.setdefault(r['source'], []).append((d, r))
    if kern: print(f'RECORDS-LINKSTREAM: {sum(kern.values())} kernel-port records left to the bake ({", ".join(sorted(kern))})')
    for s_ in EVE_ORDER: by_src.pop(s_, None)   # eve's records link into programs, not the builder (EVE_ORDER)
    unknown = sorted(set(by_src) - set(CORPUS_ORDER))
    if unknown: raise SystemExit(f'linkstream: records from sources outside the corpus: {unknown}')
    allrec = bytearray(); k = 0; ndefs = nmods = 0; unmatched = []
    for src in CORPUS_ORDER:
        defs = by_src.get(src, [])
        if not defs: continue
        spath = os.path.join(VSDIR, src)
        order = {sha(f): i for i, f in enumerate(split_forms(open(spath, 'rb').read()))}
        def dig_of(r): return r['span'].split(':', 1)[1] if r['span'] else None
        defs.sort(key=lambda dr: (0, order[dig_of(dr[1])], dr[1]['name']) if dig_of(dr[1]) in order
                  else (1, 0, dr[1]['name']))
        rec = bytearray(); clos = []
        for form, (d, r) in enumerate(defs):
            if dig_of(r) not in order: unmatched.append(r['name'])
            for m, mod, lv, sites in def_modules(d, r):
                nm = mod_name(m, r).encode('latin1')
                rec += enc_u(1) + enc_u(form) + enc_u(mod_kind(m)) + enc_u(len(nm)) + nm + enc_u(len(lv))
                for g, leaf in enumerate(lv): rec += enc_u(PLACEHOLDER + 8 * g) + enc_u(len(leaf)) + leaf
                rec += enc_u(len(mod))
                open(os.path.join(outd, f'm{k}.wasm'), 'wb').write(mod); k += 1; nmods += 1
                if m.get('cid'): clos.append((m['cid'], m['capc'], m['argc']))
            ndefs += 1
        rec += enc_u(2) + enc_u(len(clos))
        for cid, a, c in clos: x = cid.encode('latin1'); rec += enc_u(len(x)) + x + enc_u(a) + enc_u(c)
        rec += enc_u(0)
        allrec += rec
    open(os.path.join(outd, 'all.rec'), 'wb').write(allrec)
    print(f'RECORDS-LINKSTREAM: {outd} · runs {len(by_src)} · {ndefs} definitions · {nmods} modules · all.rec {len(allrec)} B')
    if unmatched:
        for n in unmatched: print(f'RECORDS-LINKSTREAM-STALE {n} (span matches no form of the current source)')
        raise SystemExit(f'linkstream: {len(unmatched)} stale records — re-mint their files before linking')

def cmd_evestream(root, outd, srcs=None):
    """eve's vendored records as ONE run, a program link's run 0 (EVE-IN-LANDING-PLAN E4; toolchain/served-stream's
    stream directory: p.rec + m<k>.wasm): EVE_ORDER's sources in closure order, each source's records by their form's
    position in the CURRENT source (linkstream's rule), every definition its own form number so the statements run in
    load order. Nothing is compiled. A record whose span matches no form of its current source is refused, as at
    linkstream. Also writes `names` (the definitions, one a line) and `macros` (a definition one of whose leaves is the
    :macro keyword, prog-h-def-meta!'s map — the served-stream manifest's rule). `srcs`: a SUBSET of the closure, in
    closure order (THE JAVA PRELUDE SERVED: toolchain/served-stream java-closure), else the whole closure"""
    srcs = srcs or EVE_ORDER
    if any(s_ not in EVE_ORDER for s_ in srcs): raise SystemExit('evestream: a source outside the closure list')
    os.makedirs(outd, exist_ok=True)
    by_src = {}; prov = {}
    for _, _, d in all_defs(root):
        r = read_record(d)
        if r['source'] in EVE_ORDER and r['link'] not in KERNEL_LINKS:
            for m in r['mods']:
                if m.get('cid'): prov.setdefault(m['cid'], (d, r))
        if r['source'] in srcs and r['link'] not in KERNEL_LINKS: by_src.setdefault(r['source'], []).append((d, r))
    missing = [s for s in srcs if s not in by_src]
    if missing: raise SystemExit(f'evestream: no records for {len(missing)} closure sources (first {missing[0]}) — eve-mint them')
    rec = bytearray(); k = 0; form = 0; clos = []; unmatched = []; names = []; macros = []
    # A SUBSET's lifted closures: a closure module is carried by the record of whichever unit of the mint first named its
    # cid (`write`: one module a cid), not always one of the subset's own — MEASURED (the Java prelude of a `Long/`
    # program): vs.interop/register-class! names clo-e5ce8de6f62b11f5, whose module eve.atom/mark-stale-workers! carries,
    # and the subset's run 0 tripped at java.util.AbstractMap's first register-class! statement. So every cid the subset's
    # modules name and none of them carries is linked from its carrier — that module alone, ahead of the subset's forms
    # (transitively: a carried closure's own leaves may name another)
    extra = []
    if srcs is not EVE_ORDER:
        have = set(); want = []
        for src in srcs:
            for d, r in by_src[src]:
                for m in r['mods']:
                    if m.get('cid'): have.add(m['cid'])
                for lv in r['leaves'].values():
                    want += [x.decode('latin1') for x in lv if x.startswith(b'clo-')]
        while want:
            cid = want.pop()
            if cid in have: continue
            if cid not in prov: raise SystemExit(f'evestream: no closure record carries {cid}')
            d, r = prov[cid]
            for m, mod, lv, sites in def_modules(d, r):
                if m.get('cid') != cid: continue
                extra.append((m, mod, lv, r)); have.add(cid)
                want += [x.decode('latin1') for x in lv if x.startswith(b'clo-')]
    for m, mod, lv, r in extra:
        nm = mod_name(m, r).encode('latin1')
        rec += enc_u(1) + enc_u(form) + enc_u(mod_kind(m)) + enc_u(len(nm)) + nm + enc_u(len(lv))
        for g, leaf in enumerate(lv): rec += enc_u(PLACEHOLDER + 8 * g) + enc_u(len(leaf)) + leaf
        rec += enc_u(len(mod))
        open(os.path.join(outd, f'm{k}.wasm'), 'wb').write(mod); k += 1
        clos.append((m['cid'], m['capc'], m['argc']))
        form += 1
    for src in srcs:
        defs = by_src[src]
        order = {sha(f): i for i, f in enumerate(split_forms(open(os.path.join(VSDIR, src), 'rb').read()))}
        def dig_of(r): return r['span'].split(':', 1)[1] if r['span'] else None
        # A LIFTED CLOSURE'S OWN RECORD (`<cid>`, no span: a harvest writes one when no unit of its own form carried the
        # module — MEASURED at c1119b8084: vs.interop's ten, minted by the C11 lane's harvest, refused the whole stream as
        # `span matches no form`) is a module, not a form: linked ahead of its source's forms, never stale for its span
        def lifted(r): return r['span'] is None and r['name'].startswith('clo-')
        defs.sort(key=lambda dr: (0, order[dig_of(dr[1])], dr[1].get('order', 0), dr[1]['name']) if dig_of(dr[1]) in order
                  else ((-1, 0, 0, dr[1]['name']) if lifted(dr[1]) else (1, 0, 0, dr[1]['name'])))
        for d, r in defs:
            if dig_of(r) not in order and not lifted(r): unmatched.append(r['name'])
            mac = False
            for m, mod, lv, sites in def_modules(d, r):
                nm = mod_name(m, r).encode('latin1')
                rec += enc_u(1) + enc_u(form) + enc_u(mod_kind(m)) + enc_u(len(nm)) + nm + enc_u(len(lv))
                for g, leaf in enumerate(lv):
                    rec += enc_u(PLACEHOLDER + 8 * g) + enc_u(len(leaf)) + leaf
                    if leaf in (b'\x02:macro', b':macro'): mac = True
                rec += enc_u(len(mod))
                open(os.path.join(outd, f'm{k}.wasm'), 'wb').write(mod); k += 1
                if m.get('cid'): clos.append((m['cid'], m['capc'], m['argc']))
            names.append(r['name'])
            if mac and '/__form' not in r['name']:
                # a macro by its VAR's name: a variadic body's record is named `\x01va<ns>/<name>` (the name its
                # make-variadic-fn looks the body up by — never renamed), a defmacro's meta unit may be `va<ns>/<name>`
                v = r['name'][3:] if r['name'].startswith('\x01va') else r['name']
                if v.startswith('va') and os.path.isdir(os.path.join(root, esc(split_name(v[2:])[0]))): v = v[2:]
                if v not in macros: macros.append(v)
            form += 1
    rec += enc_u(2) + enc_u(len(clos))
    for cid, a, c in clos: x = cid.encode('latin1'); rec += enc_u(len(x)) + x + enc_u(a) + enc_u(c)
    rec += enc_u(0)
    if unmatched:
        for n in unmatched[:20]: print(f'RECORDS-EVESTREAM-STALE {n} (span matches no form of the current source)')
        raise SystemExit(f'evestream: {len(unmatched)} stale records — re-mint their files (toolchain/eve-mint)')
    open(os.path.join(outd, 'p.rec'), 'wb').write(rec)
    open(os.path.join(outd, 'names'), 'w').write(''.join(n + '\n' for n in names))
    open(os.path.join(outd, 'macros'), 'w').write(''.join(n + '\n' for n in macros))
    open(os.path.join(outd, 'forms'), 'w').write(f'{form}\n')
    print(f'RECORDS-EVESTREAM: {outd} · sources {len(srcs)} · {form} definitions · {k} modules · '
          f'closures {len(clos)} · macros {len(macros)} · p.rec {len(rec)} B')

def resolve_dep(root, text):
    """a dependency's text -> the ONE definition whose record a stamp names (compile edges: the session's dependency
    record holds qualified names): the name itself, else — a bare name — the language namespace's (vs.core)"""
    for cand in ([text] if '/' in text[1:] else []) + (['vs.core/' + text] if '/' not in text[1:] else []):
        if os.path.exists(os.path.join(def_dir(root, cand), 'record')): return cand
    return None

def _pmangle(s):
    return s.replace('/', '--').replace('.', '-')

def resolve(root, text):
    """a leaf's text -> every definition here it names, by path (no index), by THE SESSION's census rule (boot.vs
    ses_nmatch + ses_pmatch — the rule that pulls an installed record into a request): the same name; a bare name, the
    definition of that name in any namespace here (its tail); and THE LINK's `prog--` spelling of the name or of its
    tail ("vs.core/prog--" + S', '/' -> "--", '.' -> '-'), alone, + "--<arity>" or + "--&" ($st_pfind, step (0b))"""
    out = []
    def have(c):
        if c not in out and os.path.exists(os.path.join(def_dir(root, c), 'record')): out.append(c)
    if '/' in text[1:]: have(text)
    else:
        for ns in sorted(os.listdir(root)):
            if os.path.isdir(os.path.join(root, ns)) and not ns.startswith('.'): have(unesc(ns) + '/' + text)
    for s in [text] + ([text.rsplit('/', 1)[1]] if '/' in text[1:] else []):
        base = 'vs.core/prog--' + _pmangle(s); have(base); have(base + '--&')
        for n in range(21): have(f'{base}--{n}')
    return out

def cmd_keepset(root, seeds_from, outp=None):
    """THE SELECTION CLOSURE: what a program's records reach over the records here — every leaf (the record's link
    edges, named by the census rule, `resolve`) and every dependency (its compile edges, `deps`) — to a fixed point.
    The seed: a session's dump (its p.rec's records' leaves), a census stream (`d<id>.rec`: the records not from this
    root), or a file of names"""
    texts = []
    if os.path.isdir(seeds_from) and os.path.exists(os.path.join(seeds_from, 'p.rec')):
        recs, _ = parse_prec(open(os.path.join(seeds_from, 'p.rec'), 'rb').read())
        for r in recs: texts += [lb.decode('latin1') for _, lb in r['leaves']]
    elif seeds_from.endswith('.rec'):
        recs, _, _ = parse_dstream(open(seeds_from, 'rb').read())
        for _, r in recs:
            if not r['name'] or not os.path.exists(os.path.join(def_dir(root, r['name']), 'record')):
                texts += [lb.decode('latin1') for _, lb in r['leaves']]
    else: texts = [l.strip() for l in open(seeds_from) if l.strip()]
    keep = set(); work = [t for t in texts]
    while work:
        t = work.pop()
        for n in resolve(root, t):
            if n in keep: continue
            keep.add(n); d = def_dir(root, n); r = read_record(d)
            for lv in r['leaves'].values(): work += [x.decode('latin1') for x in lv]
            dp = os.path.join(d, 'deps')
            if os.path.exists(dp): work += [l.rstrip('\n') for l in open(dp)]
    keep = sorted(keep)
    if outp:
        with open(outp, 'w') as f: f.write(''.join(n + '\n' for n in keep))
    print(f'RECORDS-CLOSURE: {len(keep)} definitions')
    return keep

# ── THE STATIC ARTIFACT: the install path's own census stream, packaged ─────────────────────────────────────────────
def parse_dstream(b):
    """a session request's record stream (boot.vs ses_wrec, `d<id>.rec`): tag 5 · k then tag 1 (the record whose module
    is m<k>.wasm) · tag 2 closures · tag 3 earlier installs · tag 6 / 7 slots · tag 0 -> ([(k, rec)], clos, installed)"""
    p = 0; recs = []; clos = []; inst = []; k = None
    while p < len(b):
        t, p = uleb(b, p)
        if t == 0: continue
        if t == 5: k, p = uleb(b, p)
        elif t == 1:
            form, p = uleb(b, p); kind, p = uleb(b, p); nl, p = uleb(b, p); name = b[p:p + nl].decode('latin1'); p += nl
            lc, p = uleb(b, p); lv = []
            for _ in range(lc):
                a, p = uleb(b, p); ll, p = uleb(b, p); lv.append((a, b[p:p + ll])); p += ll
            ml, p = uleb(b, p); recs.append((k, dict(form=form, kind=kind, name=name, leaves=lv, modlen=ml))); k = None
        elif t == 2:
            n, p = uleb(b, p)
            for _ in range(n):
                l, p = uleb(b, p); cid = b[p:p + l].decode('latin1'); p += l; a, p = uleb(b, p); c, p = uleb(b, p)
                clos.append((cid, a, c))
        elif t == 3:
            n, p = uleb(b, p)
            for _ in range(n):
                l, p = uleb(b, p); nm = b[p:p + l].decode('latin1'); p += l; ar, p = uleb(b, p); sl, p = uleb(b, p)
                inst.append((nm, ar, sl))
        elif t in (6, 7):
            n, p = uleb(b, p)
            for _ in range(n * (1 if t == 6 else 2)): _, p = uleb(b, p)
        else: raise ValueError(f'd.rec: tag {t} at {p}')
    return recs, clos, inst

def cmd_restream(sdir, stream, outd, stem='app'):
    """the census stream as THE LINK's program flavor reads a run: the stream's bytes unchanged as <stem>.rec, and each
    of its records' module m<k>.wasm (the session's) at r0/m<rk>.wasm, rk its place in the stream (boot.vs: a program
    link opens r<run>/m<rk>.wasm; the delta flavor m<first + k>.wasm) — bytes moved, nothing decided"""
    b = open(stream, 'rb').read(); recs, clos, inst = parse_dstream(b)
    if inst: raise SystemExit(f'restream: the stream carries {len(inst)} earlier installs — a static artifact needs the '
                              f"request's whole census (a session's first exec)")
    os.makedirs(os.path.join(outd, 'r0'), exist_ok=True)
    open(os.path.join(outd, stem + '.rec'), 'wb').write(b)
    for rk, (k, r) in enumerate(recs):
        shutil.copyfile(os.path.join(sdir, f'm{k}.wasm'), os.path.join(outd, 'r0', f'm{rk}.wasm'))
    print(f'RECORDS-RESTREAM: {len(recs)} records · {len(clos)} closures · {len(b)} B -> {outd}/{stem}.rec + r0/')

def _sealed_set(root, stream):
    """the stream's records that are definitions here (by their exact name) -> {name: (record sha, module shas)}"""
    recs, _, _ = parse_dstream(open(stream, 'rb').read())
    names = sorted({r['name'] for _, r in recs if r['name'] and
                    os.path.exists(os.path.join(def_dir(root, r['name']), 'record'))})
    out = {}
    for n in names:
        d = def_dir(root, n); rec = open(os.path.join(d, 'record'), 'rb').read()
        out[n] = (record_digest(rec), [sha(open(os.path.join(d, m['file']), 'rb').read()) for m in read_record(d)['mods']])
    return out, len(recs)

def cmd_seal(root, artifact, stream, builder, closure=None):
    """SEAL: the static artifact bound to what it was selected from — its sha256, the builder's, the census stream's,
    and every record of this root the stream carries (its `record` digest and its modules' digests) — and, given the
    selection closure it was installed from, that every sealed record is in it. Writes <artifact>.seal"""
    sealed, nrec = _sealed_set(root, stream)
    sel = set(l.strip() for l in open(closure)) if closure else None
    outside = sorted(n for n in sealed if sel is not None and n not in sel)
    lines = ['vs-seal 1', f'artifact {sha(open(artifact, "rb").read())} {os.path.getsize(artifact)}',
             f'builder {sha(open(builder, "rb").read())}', f'stream {sha(open(stream, "rb").read())} {nrec}']
    if closure: lines.append(f'closure {sha(open(closure, "rb").read())} {len(sel)}')
    lines += [f'record {n} {rs} {" ".join(ms)}' for n, (rs, ms) in sorted(sealed.items())]
    open(artifact + '.seal', 'w').write('\n'.join(lines) + '\n')
    print(f'RECORDS-SEAL: {artifact}.seal · {len(sealed)} records of {root} · {nrec - len(sealed)} the program\'s own'
          f' · outside the closure {len(outside)}{" " + " ".join(outside) if outside else ""}')
    return 1 if outside else 0

def cmd_verify(root, artifact, seal):
    """VERIFY: the artifact's bytes are the sealed ones, and every sealed record is the root's current record (digest
    and modules) with fresh stamps (`check`'s rule) — else the artifact is not the root's selection"""
    bad = []; recs = 0
    cur_check = {n for n, _ in cmd_check(root, quiet=True)[0]}
    for line in open(seal):
        f = line.rstrip('\n').split(' ')
        if f[0] == 'artifact' and sha(open(artifact, 'rb').read()) != f[1]: bad.append('artifact bytes differ')
        if f[0] == 'record':
            recs += 1; n = f[1]; d = def_dir(root, n)
            if not os.path.exists(os.path.join(d, 'record')): bad.append(f'{n}: deleted'); continue
            if record_digest(open(os.path.join(d, 'record'), 'rb').read()) != f[2]: bad.append(f'{n}: record changed')
            ms = [sha(open(os.path.join(d, m['file']), 'rb').read()) for m in read_record(d)['mods']]
            if ms != f[3:]: bad.append(f'{n}: modules changed')
            if n in cur_check: bad.append(f'{n}: stale')
    for x in bad: print(f'RECORDS-UNVERIFIED {x}')
    print(f'RECORDS-VERIFY: {"VALID" if not bad else "INVALID"} · {recs} sealed records · {len(bad)} problems')
    return 1 if bad else 0

def cmd_check(root, builder_of_record=None, quiet=False):
    memo = {}   # a stamp's digest: records.py's stamp rule (stamp_digest: a vs.macros definition's closure, THE MACRO EDGE)
    cur = {n: stamp_digest(root, n, memo) for n in (read_record(d)['name'] for _, _, d in all_defs(root))}
    stale = []; doubled = []; untagged = []; unpriced = []; fams = {}; minted = {}; why = []
    defs = [(d, read_record(d)) for _, _, d in all_defs(root)]
    kmint = {}
    for d, r in defs:
        n = r['name']
        # the span: a form of its source as the tree holds it now
        if r['span'] is not None and r['link'] not in KERNEL_LINKS:
            src = os.path.join(VSDIR, r['source'])
            if not os.path.exists(src): why.append((n, f'its source {r["source"]} is gone'))
            elif source_span(r) is None: why.append((n, 'its span matches no form of the current source'))
        # THE FOLD's kernel-port records (U4.4-S2): held by their span (the defn's bytes in the port; the context's text
        # is the record's own `context`), `layout kernel` (a port's layout constants are literals in its span, design §2:
        # a layout change is a span change) and their minter — the builder whose vs.wasm.encode wrote the bodies, named on
        # its own line below, not the corpus's builder of record (they are no output of the corpus mint)
        if r['link'] in KERNEL_LINKS:
            if r.get('layout') != 'kernel': why.append((n, 'a kernel-port record without `layout kernel`'))
            if r['link'] == 'kernel' and not kernel_span_ok(d, r): why.append((n, 'its span matches no defn of the current port'))
            if r['link'] == 'kernel-context' and not kernel_context_ok(d, r):
                why.append((n, 'its context is not the text its span digest names'))
            if r['link'] == 'kernel-context' and not kernel_port_ok(d, r):
                why.append((n, f'its port {r["source"]} changed since its records were written (every body is written in the'
                               f' port\'s whole index space): re-encode the port'))
            if r['link'] == 'kernel-context':
                for path in kernel_sources_ok(d): why.append((n, f'its roster source {path} changed since its records were written'))
            m = parse_minter(open(os.path.join(d, 'record'), 'rb').read()) or ('unknown', [])
            if len(m[0]) != 64: why.append((n, f'kernel minter {m[0]} is no builder sha256'))
            kmint[m[0]] = kmint.get(m[0], 0) + 1
            continue
        # the layout family: the tag is what its modules bake, by the current families
        lay = r.get('layout')
        if lay is None: untagged.append(n)
        else:
            offs = {}
            for _, o in _record_offsets(d, r):
                for k, v in o.items(): offs[k] = offs.get(k, 0) + v
            now = layout_family(offs)
            if now != lay: why.append((n, f'layout tag "{lay}" but its modules bake "{now}"'))
            for f in now.split(' '):
                if f.startswith('other='): unpriced.append((n, f))
                else: fams[f] = fams.get(f, 0) + 1
        m = parse_minter(open(os.path.join(d, 'record'), 'rb').read(), full=True) or ('unknown', [], [])
        minted[n] = (m, r['source'])
    # the evidence: cutoff pairs per source file, divergence pairs anywhere (with a record that shows each)
    size = {}; cutf = set(); div = {}
    for n, ((p, cut, dv), src) in minted.items():
        if p != 'unknown': size[p] = size.get(p, 0) + 1
        # every two builders one record names produced its bytes: the minter and each cutoff, AND two cutoffs with each
        # other (each re-mint reproduced the same bytes, so the two re-mints equal each other). MEASURED before (CP18,
        # 2026-11-23): vs.interop/__form0 reads `minter a5e9… cutoff=3535…,9556…` — 3535c2e5 and 9556c54e each reproduced
        # it — yet every 9556-minted vs.interop record read `unverified` against 3535c2e5: only minter-cutoff pairs counted
        ms = [p] + cut
        for i in range(len(ms)):
            for j in range(i + 1, len(ms)):
                if ms[i] != ms[j]: cutf.add((src, frozenset((ms[i], ms[j]))))
        for x in dv: div.setdefault(frozenset((p, x)), n)
    bor = builder_of_record or (max(sorted(size), key=lambda b: size[b]) if size else None)
    nbor = 0; equiv = set()
    for n, ((p, cut, dv), src) in sorted(minted.items()):
        if p == bor or bor in cut: nbor += 1; continue
        if p == 'unknown': why.append((n, 'minter unknown')); continue
        pair = frozenset((p, bor))
        if pair in div:
            why.append((n, f'minted by {p[:16]}, which diverged from the tree\'s builder of record {str(bor)[:16]}'
                           f' (shown by {div[pair]}: same span and dependencies, different output) — re-mint it with'
                           f' the builder of record')); continue
        if (src, pair) not in cutf:
            why.append((n, f'minted by {p[:16]}, unverified: no record of {src} shows it reproducing the output of the'
                           f' tree\'s builder of record {str(bor)[:16]} (a copied or fresh-root record)')); continue
        nbor += 1; equiv.add(p)
    # A LIFTED CLOSURE NAMED IS A LIFTED CLOSURE CARRIED: every `clo-<cid>` a record names as a leaf is a module some
    # record carries (its own `_/<cid>` record, or a module of another's). The deferred emit files a closure under the
    # definition framed before it, sometimes another source's; a re-mint of that other source alone (toolchain/eve-mint
    # over a sub-list) rewrites the carrier without it and orphans the namer. MEASURED (CP18, 2026-11-23): vs.interop
    # re-minted alone (960308f11d, then CP18's step 4) dropped 8 closures java.util.AbstractMap's records name (CP17 carried
    # them in vs.interop/invoke, invoke*, -read-builtin): eve's bundle install answered `E 6 0 5 … register-class!` and
    # every eve program failed — while this check read stale 0
    carried = set(); named = {}
    for d, r in defs:
        if r['name'].startswith('clo-'): carried.add(r['name'])
        for l in open(os.path.join(d, 'record'), 'rb').read().decode('latin1').split('\n'):
            if l.startswith('module clo-'): carried.add(l.split(' ', 2)[1])
            elif l.startswith('leaf '):
                m = re.search(r'"(clo-[0-9a-f]{16})"$', l)
                if m: named.setdefault(m.group(1), r['name'])
    for c, n in sorted(named.items()):
        if c not in carried:
            why.append((n, f'names the lifted closure {c}, which no record carries (a re-mint of its carrier\'s source'
                           f' alone dropped it): re-mint the closure\'s sources together'))
    members = [bor] + sorted(equiv)
    for d, r in defs:
        bd = os.path.join(d, 'built'); n = r['name']
        if not os.path.isdir(bd): continue
        seen = {}
        for f in os.listdir(bd):
            dep, dig = f.rsplit('@', 1); dep = unesc(dep); seen.setdefault(dep, []).append(dig)
        for dep, digs in seen.items():
            if len(digs) > 1: doubled.append((n, dep))
            elif dep in cur and digs[0] != cur[dep]: stale.append((n, dep))
            elif dep not in cur: stale.append((n, dep + ' (deleted)'))
    for n, f in unpriced: why.append((n, f'bakes an immediate of no current layout family ({f})'))
    for n in untagged: why.append((n, 'no layout line (back-fill: records.py layout <root>)'))
    out = print if not quiet else (lambda *a, **k: None)
    for n, dep in stale: out(f'RECORDS-STALE {n} built against an older {dep}')
    for n, w in why: out(f'RECORDS-STALE {n}: {w}')
    for n, dep in doubled: out(f'RECORDS-DOUBLED {n} stamps two versions of {dep} (a merge: recompile)')
    stale = stale + why
    if kmint: out(f'RECORDS-CHECK-KERNEL: {sum(kmint.values())} kernel-port records · layout kernel · minter '
                  + ' '.join(f'{m[:16]} {c}' for m, c in sorted(kmint.items())))
    out(f'RECORDS-CHECK: definitions {len(cur)} · stale {len({n for n, _ in stale})} · doubled {len(doubled)} · layout '
        + ' '.join(f'{k} {fams.get(k, 0)}' for k in ('value', 'collection', 'none'))
        + f' · untagged {len(untagged)} · unpriced {len(unpriced)} · minter {str(bor)[:16]} {nbor}'
        + (f' (shown equivalent per file: {" ".join(b[:16] for b in members if b != bor)})' if len(members) > 1 else '')
        + (f' · diverged {" ".join(f"{sorted(x)[0][:16]}/{sorted(x)[-1][:16]}" for x in sorted(div, key=sorted))}' if div else ''))
    return stale, doubled

def _record_offsets(d, r):
    """[(module file, {offset: count})] for a record's modules, from their bytes in the tree"""
    out = []
    for m in r['mods']:
        mp = os.path.join(d, m['file'])
        out.append((m['file'], mem_offsets(open(mp, 'rb').read() if os.path.exists(mp) else b'')))
    return out

def cmd_layout(root):
    """the back-fill: every record's `layout` line recomputed from its own modules' bytes (the census rule), written
    in place of the one it has (or appended); no other byte of `record` changes, so no stamp moves (record_digest)"""
    n = changed = 0
    for _, _, d in all_defs(root):
        rp = os.path.join(d, 'record'); raw = open(rp, 'rb').read().decode('latin1')
        if read_record(d)['link'] in KERNEL_LINKS: continue   # `layout kernel`, written by toolchain/kernel-records
        offs = {}
        for _, o in _record_offsets(d, read_record(d)):
            for k, v in o.items(): offs[k] = offs.get(k, 0) + v
        tag = f'layout {layout_family(offs)}'; lines = [l for l in raw.split('\n') if l]
        at = [i for i, l in enumerate(lines) if l.startswith('layout ')]
        if at: lines = [tag if i == at[0] else l for i, l in enumerate(lines) if i not in at[1:]]
        else:   # before the minter line when there is one (record_text's order: layout, then with_minter's line)
            k = next((i for i, l in enumerate(lines) if l.startswith('minter ')), len(lines)); lines.insert(k, tag)
        new = '\n'.join(lines) + '\n'
        n += 1
        if new != raw: open(rp, 'wb').write(new.encode('latin1')); changed += 1
    print(f'RECORDS-LAYOUT: {n} records · {changed} rewritten')

def cmd_minter(root, minter):
    """the back-fill: a `minter <sha>` line on every record that has none (from the receipts; `unknown` when they do
    not establish it) — a record that already names its minter is left alone"""
    n = changed = 0
    for _, _, d in all_defs(root):
        rp = os.path.join(d, 'record'); raw = open(rp, 'rb').read().decode('latin1'); n += 1
        if parse_minter(raw) is None:
            open(rp, 'wb').write((raw + f'minter {minter}\n').encode('latin1')); changed += 1
    print(f'RECORDS-MINTER: {n} records · {changed} given minter {minter}')

def cmd_census(root):
    """THE LAYOUT-CONSTANT CENSUS over the tree (the 2026-10-29 method, in this file's walk): per immediate its
    instructions and modules; per family its modules and RECORDS (a record is valid or stale as a whole)"""
    imm_i = {}; imm_m = {}; nmod = nmem = nins = 0
    fam_m = {'value': 0, 'collection': 0}; fam_r = {}; both = []; none = 0; nrec = 0; nzv = 0
    for _, _, d in all_defs(root):
        r = read_record(d); nrec += 1; roffs = {}
        for _, o in _record_offsets(d, r):
            nmod += 1
            if not o: continue
            nmem += 1; nins += sum(o.values())
            if any(k in o for k in LAYOUT_VALUE if k): nzv += 1
            for k, v in o.items():
                imm_i[k] = imm_i.get(k, 0) + v; imm_m[k] = imm_m.get(k, 0) + 1; roffs[k] = roffs.get(k, 0) + v
            for f, st in (('value', LAYOUT_VALUE), ('collection', LAYOUT_COLLECTION)):
                if any(k in o for k in st): fam_m[f] += 1
        tag = layout_family(roffs); fam_r[tag] = fam_r.get(tag, 0) + 1
        if tag.startswith('value collection'): both.append(r['name'])
        if tag == 'none': none += 1
    print(f'LAYOUT-CENSUS: records {nrec} · modules {nmod} · with a load or store {nmem} · load/store instructions {nins}'
          f' · distinct immediates {len(imm_i)}')
    for k in sorted(imm_i):
        fam = 'value' if k in LAYOUT_VALUE else 'collection' if k in LAYOUT_COLLECTION else 'OTHER'
        print(f'LAYOUT-IMM {k} {fam}: instructions {imm_i[k]} · modules {imm_m[k]}')
    print(f'LAYOUT-MODULES: value {fam_m["value"]} (a nonzero value offset {nzv}) · collection {fam_m["collection"]}')
    vr = sum(c for t, c in fam_r.items() if 'value' in t.split(' '))
    cr = sum(c for t, c in fam_r.items() if 'collection' in t.split(' '))
    print(f'LAYOUT-RECORDS: value {vr} · collection {cr} · both {len(both)} · none {none} · per tag '
          + ' · '.join(f'"{t}" {c}' for t, c in sorted(fam_r.items())))
    for n in both: print(f'LAYOUT-BOTH {n}')

def cmd_family(root, fam):
    """the records a change to one layout family must re-emit: every record whose `layout` line names it"""
    out = sorted(read_record(d)['name'] for _, _, d in all_defs(root)
                 if fam in (read_record(d).get('layout') or '').split(' '))
    for n in out: print(n)
    print(f'RECORDS-FAMILY {fam}: {len(out)} records', file=sys.stderr)

def cmd_stats(root, names=None):
    defs = all_defs(root)
    if names: want = set(names); defs = [x for x in defs if read_record(x[2])['name'] in want]
    files = 0; tot = 0; by = {}
    for _, _, d in defs:
        for dp, _, fs in os.walk(d):
            for f in fs:
                sz = os.path.getsize(os.path.join(dp, f)); files += 1; tot += sz
                ext = 'stamp' if os.path.basename(dp) == 'built' else (f.rsplit('.', 1)[1] if '.' in f else f)
                c = by.setdefault(ext, [0, 0]); c[0] += 1; c[1] += sz
    print(f'RECORDS-STATS: definitions {len(defs)} · files {files} · bytes {tot} · per def {tot / max(1, len(defs)):.0f} B'
          f' · {files / max(1, len(defs)):.1f} files')
    for k, (n, b) in sorted(by.items()): print(f'  {k:7s} files {n:6d} bytes {b:10d}')
    return dict(defs=len(defs), files=files, bytes=tot, by=by)

if __name__ == '__main__':
    a = sys.argv[1:]
    if not a: print(__doc__); sys.exit(2)
    if a[0] == 'write': cmd_write(a[1], a[2], a[3], a[4:])
    elif a[0] == 'stamps': cmd_stamps(a[1])
    elif a[0] == 'bundle':
        tp = '--templates' in a; ko = '--keep-order' in a; a = [x for x in a if x not in ('--templates', '--keep-order')]
        cmd_bundle(a[1], a[2], a[3:] if a[3:] and not a[3].startswith('@') else
                   [l.strip() for l in open(a[3][1:]) if l.strip()] if a[3:] else [], templates=tp, keep_order=ko)
    elif a[0] == 'stream':
        ex = None; rest = a[3:]
        if rest and rest[0].startswith('--session='): ex = rest[0].split('=', 1)[1]; rest = rest[1:]
        names = [l.strip() for l in open(rest[0][1:])] if rest and rest[0].startswith('@') else rest
        cmd_stream(a[1], a[2], names, ex)
    elif a[0] == 'linkstream': cmd_linkstream(a[1], a[2])
    elif a[0] == 'evestream': cmd_evestream(a[1], a[2], [l.strip() for l in open(a[3]) if l.strip()] if len(a) > 3 else None)
    elif a[0] in ('closure', 'keepset'): cmd_keepset(a[1], a[2], a[4] if len(a) > 4 and a[3] == '--out' else None)
    elif a[0] == 'restream': cmd_restream(a[1], a[2], a[3], *(a[4:5]))
    elif a[0] == 'seal': sys.exit(cmd_seal(a[1], a[2], a[3], a[4], a[5] if len(a) > 5 else None))
    elif a[0] == 'verify': sys.exit(cmd_verify(a[1], a[2], a[3]))
    elif a[0] == 'check':
        st, db = cmd_check(a[1], a[3] if len(a) > 3 and a[2] == '--builder-of-record' else None)
        sys.exit(1 if st or db else 0)
    elif a[0] == 'stats': cmd_stats(a[1], a[2:] or None)
    elif a[0] == 'layout': cmd_layout(a[1])
    elif a[0] == 'census': cmd_census(a[1])
    elif a[0] == 'family': cmd_family(a[1], a[2])
    elif a[0] == 'minter': cmd_minter(a[1], a[2])
    else: print(__doc__); sys.exit(2)
