#!/usr/bin/env python3
# serving-table.py — THE SERVING TABLE (model-migration D6-107, narrowed per D6-110): the corpus record
# defs the pair can be asked to serve by name, as [name, params, results, sig] rows, derived from the
# records tree alone.
#
# The by-form cut's template is synthesized (bake.vs stub-template): its member candidates were boot's
# corpus imports plus a hand-listed dozen value members, so the dispatchers' member/alias arms — the arms
# the classic bake derived from the previous pair's member table (vs.core/-c2-nth2 for nth/2, vs.core/
# vs-apply, vs.reader/read-string, ...) — never synthesized, and the cut pair refused to compile any
# program whose session units resolve those names (X 4 0 1361 str and kin). This table is the records-side
# replacement for the frozen pair's member table: bake.vs turns each row into a stub member of the
# template (THE LINK's $lk_repoint supersedes the stub with the stream record's def), interns the name,
# and the unchanged plan-names/leg-arms passes disambiguate arms over the completed export set.
#
# ADMISSION (D6-110): a def becomes a row only if its name is listed in toolchain/serving-names.txt —
# the serving surface of record: the members the compile side resolves by name that the stub template
# lacks (the D6-107 deficit measurement). The first cut with an unrestricted table interned all 5,352
# corpus defs (~10.6k canonical leaves) and pairlink died at boot.vs's 8,192-leaf cap (die 116); the
# narrowed table keeps the template's canonical leaves near the frozen template's ~1.5k. A listed name
# with no records def FAILS the staging loudly — a rotted list must not silently shrink the surface.
#
# A row is one def of a corpus namespace (records/<ns>/<def>/ with a `record` file whose module row reads
# kind=1 and a fn.wasm beside it): params/results are the def's fn.wasm function type; sig is "r" when
# the def's source form is variadic (an arglist containing &) and "-" otherwise — a variadic member is
# served as a value through the closure chains, never as a fixed-arity dispatcher arm (bake.vs
# member-sigs). Kernel-port namespaces (vs.kernel.wasm.*) are NOT rows: their members are assembled
# into the cut itself and reached through the ground tables, not the stream.
#
# Run as `python3 -I vs/toolchain/serving-table.py <vs-dir> <out>`: writes the rows sorted by name, one
# per line, tab-separated. Deterministic in the records tree's def set: a body-only record change that
# keeps the def's name, type and variadicity does not move the table (byform-cut hashes it into cut-key,
# so a def-set change re-cuts and a body change relinks over the same cut).
import os, re, sys

def uleb(b, i):
    r = 0; s = 0
    while True:
        x = b[i]; i += 1; r |= (x & 0x7f) << s
        if not (x & 0x80): return r, i
        s += 7

def fn_type(path):
    """(params, results) of the first defined function of the wasm module at path, or None."""
    b = open(path, 'rb').read()
    if b[:4] != b'\0asm': return None
    i = 8; secs = {}
    while i < len(b):
        sid = b[i]; i += 1; size, i = uleb(b, i)
        secs.setdefault(sid, []).append((i, size)); i += size
    if 1 not in secs or 3 not in secs: return None
    types = []
    off, _ = secs[1][0]; n, j = uleb(b, off)
    for _ in range(n):
        if b[j] != 0x60: return None
        j += 1
        np, j = uleb(b, j); j += np
        nr, j = uleb(b, j); j += nr
        types.append((np, nr))
    off, _ = secs[3][0]; n, j = uleb(b, off)
    if n == 0: return None
    ti, j = uleb(b, j)
    return types[ti]

def unmangle(d):
    return (d.replace('%3f', '?').replace('%21', '!').replace('%3d', '=')
             .replace('%2b', '+').replace('%2a', '*').replace('%3e', '>'))

_file_index = {}

def _skip_ws(text, i):
    n = len(text)
    while i < n:
        if text[i] in ' \t\r\n,': i += 1
        elif text[i] == ';':
            while i < n and text[i] != '\n': i += 1
        else: break
    return i

def _form_end(text, i):
    """end index (exclusive) of the form starting at i, or None. Strings are
    escape-aware; brackets nest."""
    n = len(text)
    if i >= n: return None
    ch = text[i]
    if ch == '"':
        j = i + 1
        while j < n:
            if text[j] == '\\': j += 2; continue
            if text[j] == '"': return j + 1
            j += 1
        return n
    if ch in '([{':
        depth = 0; j = i
        while j < n:
            c = text[j]
            if c == '"':
                j = _form_end(text, j); continue
            if c == ';':
                while j < n and text[j] != '\n': j += 1
                continue
            if c in '([{': depth += 1
            elif c in ')]}':
                depth -= 1
                if depth == 0: return j + 1
            j += 1
        return n
    j = i
    while j < n and text[j] not in ' \t\r\n,()[]{}";': j += 1
    return j

def _has_rest(text, i, j):
    return bool(re.search(r'(?<![\w&])&(?![\w&])', text[i:j]))

def file_sigs(vsdir, source):
    """{def tail name: sig} for every defn in one source file, classified by the
    defn HEAD only (the old any-arglist scan read bodies and later defns, so
    multi-arity defs read plain and plain defs read variadic -- both poisoned
    bake's alias-arms exactly-one rule): "m" for a multi-arity head, "r" for a
    single arglist carrying a bare &, "-" otherwise."""
    if source in _file_index: return _file_index[source]
    try:
        text = open(os.path.join(vsdir, source), encoding='utf-8', errors='replace').read()
    except OSError:
        _file_index[source] = {}
        return {}
    out = {}
    for m in re.finditer(r'\(defn?-?\s+([^\s\[\]{}()]+)', text):
        tail = m.group(1)
        i = _skip_ws(text, m.end())
        if i < len(text) and text[i] == '"':
            i = _skip_ws(text, _form_end(text, i))
        if i < len(text) and text[i] == '{':
            i = _skip_ws(text, _form_end(text, i))
        sig = '-'
        if i < len(text) and text[i] == '[':
            j = _form_end(text, i)
            sig = 'r' if _has_rest(text, i, j) else '-'
        elif i < len(text) and text[i] == '(':
            clauses = 0; rest = False
            while i < len(text) and text[i] == '(':
                j = _form_end(text, i)
                k = _skip_ws(text, i + 1)
                if k < len(text) and text[k] == '[':
                    e = _form_end(text, k)
                    if _has_rest(text, k, e): rest = True
                clauses += 1
                i = _skip_ws(text, j)
            sig = 'm' if clauses > 1 else ('r' if rest else '-')
        out[tail] = sig
    _file_index[source] = out
    return out

def main():
    vsdir, out = sys.argv[1], sys.argv[2]
    admitted = set()
    listpath = os.path.join(vsdir, 'toolchain', 'serving-names.txt')
    for line in open(listpath, encoding='utf-8'):
        line = line.strip()
        if line and not line.startswith('#'): admitted.add(line)
    records = os.path.join(vsdir, 'records')
    # eve's vendored records (toolchain/eve-closure.txt) are PROGRAM code — a program that requires eve links them as its
    # run 0 — never the builder's members, so never a serving row (records.py linkstream skips the same sources).
    # MEASURED before (probe link of 2026-11-19, records with eve's bodies): rule B admitted eve.core/assoc and the bake
    # stopped `Z3-v: assoc resolves to 3 exports`
    evesrc = {l.strip() for l in open(os.path.join(vsdir, 'toolchain', 'eve-closure.txt'), encoding='utf-8') if l.strip()}
    # K6: the cohost family (toolchain/cohost-closure.txt) is THE SESSION's — the builder pair links the corpus alone
    # (records.vs linkstream-pair), so on a pair link (BYFORM_LINK_POLICY not redef) its records are no serving row either.
    # MEASURED (the K6 pair 4077b10ffd9a74af, 2026-12-15): 55 family rows became 55 trapping stub members and their
    # dispatcher arms in a pair that links no family record.
    if os.environ.get('BYFORM_LINK_POLICY', '') != 'redef':
        cpath = os.path.join(vsdir, 'toolchain', 'cohost-closure.txt')
        if os.path.exists(cpath):
            evesrc |= {l.strip() for l in open(cpath, encoding='utf-8') if l.strip()}
    rows = []
    for ns in sorted(os.listdir(records)):
        if ns.startswith('vs.kernel.wasm.'): continue
        nsdir = os.path.join(records, ns)
        if not os.path.isdir(nsdir): continue
        for d in sorted(os.listdir(nsdir)):
            ddir = os.path.join(nsdir, d)
            rec = os.path.join(ddir, 'record')
            fnw = os.path.join(ddir, 'fn.wasm')
            if not (os.path.isfile(rec) and os.path.isfile(fnw)): continue
            head = open(rec, encoding='utf-8', errors='replace').read(2048)
            name = None; source = None; kind = None
            for line in head.splitlines():
                if line.startswith('name '): name = line[5:].strip()
                elif line.startswith('source '): source = line[7:].strip()
                elif line.startswith('module '):
                    m = re.search(r'kind=(\d+)', line)
                    if m: kind = int(m.group(1))
            if not name or kind != 1: continue
            if source in evesrc: continue
            t = fn_type(fnw)
            if t is None: continue
            params, results = t
            if results != 1: continue
            tail = name.split('/', 1)[1] if '/' in name else name
            sig = file_sigs(vsdir, source).get(tail, '-') if source else '-'
            # admission, two rules: (A) the checked-in serving-names.txt (plain
            # defs the compile side serves by name, from the D6-107 deficit
            # measurement); (B) EVERY def whose head sig is non-plain (rest or
            # multi) -- the record stream carries no signature, so the link can
            # only give such a def a plain row and by-name calls to it at other
            # arities fall through to the dispatcher unserved (D6-118 GROUP A:
            # vs-str, vs-println, swap!, ...). The template must carry them
            # with their true sigs. A non-plain member never fits alias-arms'
            # plain test, so rule B cannot poison a bare alias.
            if name not in admitted and sig == '-': continue
            if params == 0 and name not in admitted: continue
            rows.append((name, params, results, sig))
    missing = admitted - {r[0] for r in rows}
    if missing:
        sys.stderr.write("serving-table: serving-names.txt names defs with no records member: "
                         + " ".join(sorted(missing)) + "\n")
        sys.exit(1)
    rows.sort()
    with open(out, 'w') as f:
        for name, params, results, sig in rows:
            f.write(f"{name}\t{params}\t{results}\t{sig}\n")
    print(f"SERVING-TABLE: {len(rows)} rows")

if __name__ == '__main__':
    main()
