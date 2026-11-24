#!/usr/bin/env python3
"""pmint.py — the PARALLEL RECORDS MINT (acceleration lane C, Phase C of the compiler-acceleration plan).

PRODUCTION COPY (accel-wiring lane, 2026-10-23): this is lane C round 1's driver, copied from
docs/port-gap-closure/coordination/data/accel-parallel-mint/pmint.py (the lane evidence, frozen) with ONE
change — the L1 mint machinery it imports is the toolchain's own records.py, its sibling here (records.py is
mint.py's production copy, paths re-based; the two writers are byte-identical, proven by the accel-wiring
lane over a shared session dump). Driven in production by vs/toolchain/mint-records; pmint2.py is the
round-2 driver that supersedes this one's schedule and merge.

Same product as L1's serial mint (whole-file sessions + records.py write/stamps): the records tree under a root,
byte-identical to the serial mint's tree over the same sources and builder. The parallelism:

  * Files are independent session worlds (the serial mint used one fresh session per file) — they run
    concurrently.
  * Within a file, the defs are sharded. A worker session compiles its shard PLUS the shard's
    transitive compile-time closure (the defs whose entries the shard's compilations READ — the
    session's kind-1/2 dependency rows: inlining and entry reads; kind-0 rows are by-name references
    that link at install and do not affect the emitted bytes).
  * A worker's input file is the ORIGINAL file with every def form outside its set blanked to
    newlines — the same number of lines, so byte spans and vs.pos line bases are untouched — with the
    ns form, all original declares and all non-def forms kept verbatim, and one injected
    `(declare <all the file's def names>)` written onto the blank line after the ns form (the line
    count is unchanged) so by-name references to blanked siblings resolve exactly as the serial
    session resolved them.
  * Each worker writes its dump with mint.py write into its own scratch root; the merge renames
    whole definition directories into the output tree (atomic per definition), verifies that every
    scratch copy of a definition is byte-identical, and finishes with mint.py stamps + check.

The schedule (def names, form spans, dependency kinds) is derived from a REFERENCE DUMP: a serial
session's ses.out + p.rec over the same sources (produced by `pmint.py serial`, which is also the
timing control). No session state is shared between workers; there is no `inst` anywhere (an
installed record is link state, not analyzer state — measured, see the lane STATUS).

Commands:
  serial  <work> <out-root> <builder> <jobs> <src-rel>=<logical> ...   whole-file sessions, one per
          file (all files may still run concurrently with jobs>1 — the per-file session is the serial
          unit), mint.py write, stamps, check. Dumps stay in <work>/serial/<stem>/.
  plan    <work> <plan.json>                                           schedule from <work>/serial dumps
  run     <work> <plan.json> <out-root> <builder> <jobs> [shard-size]  the parallel mint
  merge   <work> <plan.json> <out-root>                                merge an existing <work>/par set
  verify  <rootA> <rootB>                                              recursive byte comparison, per-file summary
"""
import concurrent.futures as CF
import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import sys
import time

sys.dont_write_bytecode = True   # loaded by path like the other toolchain tools: leave no __pycache__

HERE = os.path.dirname(os.path.abspath(__file__))
MINT_PATH = os.path.join(HERE, 'records.py')


def load_mint():
    spec = importlib.util.spec_from_file_location('l1mint', MINT_PATH)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


MINT = load_mint()


def sha(b):
    return hashlib.sha256(b).hexdigest()


# ── session running ──────────────────────────────────────────────────────────────────────────────────
def run_session(builder, sdir, stem):
    """one resident session of the pair builder over sdir (preopened as /): requests from in.txt,
    rows to ses.out. Returns (rc, wall). The pair builder's posture — no VS_UNI_FRAME (gen1's)."""
    cmd = ['wasmtime', 'run', '-W', 'threads=y', '-W', 'shared-memory=y', '-W', 'exceptions=y',
           '-W', 'max-wasm-stack=67108864', '--dir', sdir + '::/', builder, 'session', stem]
    t0 = time.time()
    with open(os.path.join(sdir, 'in.txt'), 'rb') as fin, \
            open(os.path.join(sdir, 'ses.out'), 'wb') as fout, \
            open(os.path.join(sdir, 'ses.err'), 'wb') as ferr:
        rc = subprocess.run(cmd, stdin=fin, stdout=fout, stderr=ferr, cwd=sdir).returncode
    return rc, time.time() - t0


def load_in_txt(base):
    return f'load 1 {len(base.encode())}\n{base}dump 2 0\n'.encode()


def count_rows(sdir, tag):
    p = os.path.join(sdir, 'ses.out')
    if not os.path.exists(p):
        return -1
    n = 0
    with open(p, encoding='latin1') as f:
        for line in f:
            if line.startswith(tag + ' '):
                n += 1
    return n


# ── source analysis (from a reference dump) ──────────────────────────────────────────────────────────
def forms_with_offsets(srcbytes):
    """every top-level form's (start, end) in source order — mint.split_forms texts located sequentially"""
    out = []
    pos = 0
    for f in MINT.split_forms(srcbytes):
        i = srcbytes.index(f, pos)
        out.append((i, i + len(f)))
        pos = i + len(f)
    return out


def analyze_file(ref_sdir, logical, base):
    """-> dict(source, base, defs=[{name,s,e,deps12,deps0}], forms=[{s,e,kind,name?}], ns_end,
    inject_at) from the reference session dir (holds the source copy + ses.out + p.rec)."""
    srcbytes = open(os.path.join(ref_sdir, base), 'rb').read()
    units, recs, clos = MINT.units_of(ref_sdir, os.path.join(ref_sdir, 'ses.out'),
                                      {1: (logical, base)})
    defs = []
    for src, us in units.items():
        for u in us:
            if u['name'] is None or u['s'] is None:
                continue
            d12, d0 = [], []
            for n, k in (u['deps'] or []):
                (d12 if k in (1, 2) else d0).append(n)
            defs.append(dict(name=u['name'], s=u['s'], e=u['e'],
                             deps12=sorted(set(d12)), deps0=sorted(set(d0))))
    defs.sort(key=lambda d: d['s'])
    defspan = {(d['s'], d['e']): d['name'] for d in defs}
    forms = []
    for s, e in forms_with_offsets(srcbytes):
        text = srcbytes[s:e].decode('latin1')
        if (s, e) in defspan:
            kind, name = 'def', defspan[(s, e)]
        elif text.startswith('(ns '):
            kind, name = 'ns', None
        elif text.startswith('(declare'):
            kind, name = 'declare', None
        else:
            kind, name = 'other', None
        forms.append(dict(s=s, e=e, kind=kind, name=name))
    ns = next(f for f in forms if f['kind'] == 'ns')
    # the injection point: an empty line (two consecutive \n) between the ns form's end and the next
    # form's start; the declare text replaces that empty line, line count unchanged.
    nxt = min((f['s'] for f in forms if f['s'] > ns['s']), default=len(srcbytes))
    seg = srcbytes[ns['e']:nxt]
    inject_at = None
    i = seg.find(b'\n\n')
    if i >= 0:
        inject_at = ns['e'] + i + 1  # offset of the empty line's own \n — text goes before it
    return dict(source=logical, base=base, stem=base[:-3] if base.endswith('.vs') else base,
                defs=defs, forms=forms, ns_end=ns['e'], inject_at=inject_at,
                nbytes=len(srcbytes))


def schedule(finfo, shard_size):
    """shards over the file's defs in source order (kind-1/2 edges point backward in source order,
    so a source-ordered shard's closure is well-defined); each task = shard + transitive in-file
    kind-1/2 closure. Returns [{shard: [names], set: [names]}]."""
    names = [d['name'] for d in finfo['defs']]
    inset = set(names)
    deps12 = {d['name']: [x for x in d['deps12'] if x in inset] for d in finfo['defs']}
    order = {n: i for i, n in enumerate(names)}

    def closure(seed):
        seen = set(seed)
        stack = list(seed)
        while stack:
            for x in deps12.get(stack.pop(), []):
                if x not in seen:
                    seen.add(x)
                    stack.append(x)
        return seen

    tasks = []
    for i in range(0, len(names), shard_size):
        shard = names[i:i + shard_size]
        tasks.append(dict(shard=shard, set=sorted(closure(shard), key=lambda n: order[n])))
    return tasks


def blanked_file(finfo, keep, workdir):
    """the worker's input: original bytes with def forms outside `keep` replaced by the same number
    of newlines, plus the injected all-names declare at the recorded blank line (if any def is
    blanked and an injection point exists)."""
    src = open(os.path.join(workdir, finfo['base']), 'rb').read()
    keep = set(keep)
    cuts = []   # (start, end, replacement) in original offsets
    blanked = 0
    for f in finfo['forms']:
        if f['kind'] == 'def' and f['name'] not in keep:
            seg = src[f['s']:f['e']]
            cuts.append((f['s'], f['e'], b'\n' * seg.count(b'\n')))
            blanked += 1
    if blanked and finfo['inject_at'] is not None:
        decl = ('(declare ' + ' '.join(d['name'].split('/', 1)[1] if '/' in d['name'] else d['name']
                                       for d in finfo['defs']) + ')').encode()
        cuts.append((finfo['inject_at'], finfo['inject_at'], decl))
    out = bytearray()
    cur = 0
    for s, e, rep in sorted(cuts):
        out += src[cur:s]
        out += rep
        cur = e
    out += src[cur:]
    return bytes(out), blanked


# ── serial (the control + reference-dump producer) ───────────────────────────────────────────────────
def do_serial(work, out_root, builder, jobs, files):
    """files: [(ref-src-path, logical, base)] — copies each source into work/serial/<stem>/, runs the
    whole-file session, writes into out_root, stamps, checks. Returns per-file rows."""
    sroot = os.path.join(work, 'serial')
    os.makedirs(sroot, exist_ok=True)
    rows = []

    def one(spec):
        srcpath, logical, base = spec
        stem = base[:-3] if base.endswith('.vs') else base
        d = os.path.join(sroot, stem)
        os.makedirs(d, exist_ok=True)
        for junk in os.listdir(d):
            if junk.startswith('m') and junk.endswith('.wasm') or junk in ('p.rec', 'ses.out', 'ses.err'):
                os.remove(os.path.join(d, junk))
        shutil.copy(srcpath, os.path.join(d, base))
        json.dump(dict(logical=logical, base=base), open(os.path.join(d, 'meta.json'), 'w'))
        open(os.path.join(d, 'in.txt'), 'wb').write(load_in_txt(base))
        rc, wall = run_session(builder, d, stem)
        errs = count_rows(d, 'E')
        rows.append(dict(file=logical, rc=rc, wall=wall, errors=errs, dir=d))
        return rows[-1]

    with CF.ThreadPoolExecutor(max_workers=jobs) as ex:
        list(ex.map(one, files))
    for r in sorted(rows, key=lambda r: r['file']):
        print(f"SERIAL {r['file']}: rc {r['rc']} · wall {r['wall']:.1f}s · E rows {r['errors']}", flush=True)
        if r['rc'] != 0 or r['errors'] != 0:
            raise SystemExit(f"serial session failed for {r['file']}")
    for spec in files:
        srcpath, logical, base = spec
        stem = base[:-3] if base.endswith('.vs') else base
        d = os.path.join(sroot, stem)
        MINT.cmd_write(d, os.path.join(d, 'ses.out'), out_root, [f'1={logical}:{base}'])
    MINT.cmd_stamps(out_root)
    st, db = MINT.cmd_check(out_root)
    if st or db:
        raise SystemExit('serial tree check failed')
    return rows


# ── parallel run ─────────────────────────────────────────────────────────────────────────────────────
def do_run(work, plan, out_root, builder, jobs, shard_size):
    proot = os.path.join(work, 'par')
    os.makedirs(proot, exist_ok=True)
    tasks = []
    for fi, finfo in enumerate(plan['files']):
        for ti, t in enumerate(schedule(finfo, shard_size)):
            tasks.append((fi, ti, finfo, t))
    print(f'PAR: {len(tasks)} tasks over {len(plan["files"])} files · jobs {jobs}', flush=True)
    results = []

    def one(task):
        fi, ti, finfo, t = task
        tag = f'f{fi}t{ti}'
        d = os.path.join(proot, tag)
        sdir = os.path.join(d, 'ses')
        os.makedirs(sdir, exist_ok=True)
        src = blanked_file(finfo, t['set'], os.path.join(work, 'serial',
                                                        finfo['stem']))[0]
        open(os.path.join(sdir, finfo['base']), 'wb').write(src)
        open(os.path.join(sdir, 'in.txt'), 'wb').write(load_in_txt(finfo['base']))
        rc, wall = run_session(builder, sdir, finfo['stem'])
        errs = count_rows(sdir, 'E')
        scratch = os.path.join(d, 'root')
        if rc == 0 and errs == 0:
            import io, contextlib
            with contextlib.redirect_stdout(io.StringIO()):
                MINT.cmd_write(sdir, os.path.join(sdir, 'ses.out'), scratch,
                               [f"1={finfo['source']}:{finfo['base']}"])
        r = dict(tag=tag, file=finfo['source'], shard=t['shard'], set=t['set'], rc=rc,
                 wall=wall, errors=errs, scratch=scratch)
        results.append(r)
        print(f"PAR {tag} {finfo['source']} shard {len(t['shard'])}+closure "
              f"{len(t['set']) - len(t['shard'])}: rc {rc} · wall {wall:.1f}s · E {errs}", flush=True)
        return r

    with CF.ThreadPoolExecutor(max_workers=jobs) as ex:
        list(ex.map(one, tasks))
    bad = [r for r in results if r['rc'] != 0 or r['errors'] != 0]
    if bad:
        raise SystemExit(f'{len(bad)} worker sessions failed: {[r["tag"] for r in bad]}')
    json.dump(results, open(os.path.join(proot, 'results.json'), 'w'), indent=1)
    do_merge(work, plan, out_root, results)
    return results


def dir_bytes(d, skip=()):
    """{relative path: sha} for every file under a definition directory"""
    out = {}
    for dp, _, fs in os.walk(d):
        for f in fs:
            if f in skip:
                continue
            p = os.path.join(dp, f)
            out[os.path.relpath(p, d)] = sha(open(p, 'rb').read())
    return out


def parse_pos(p):
    """a pos file's marks as (role, (fl, ln, col, eln, ecol), macro, offset) — the offset indexes
    the RAW session module (its byte layout depends on the session's intern history); every other
    field is a property of the compiled definition."""
    marks = []
    role = None
    for line in open(p):
        line = line.rstrip('\n')
        if line.startswith('== '):
            role = line[3:]
            continue
        if line.startswith('vs-pos'):
            continue
        f = line.split(' ')
        marks.append((role, tuple(f[1:6]), f[6] if len(f) > 6 else '', int(f[0]) if f[0].isdigit() else f[0]))
    return marks


def pos_relation(pa, pb):
    """'same' | 'offset-only' | 'structural' | 'presence' for two pos paths (either may not exist)"""
    ea, eb = os.path.exists(pa), os.path.exists(pb)
    if not ea and not eb:
        return 'same'
    if ea != eb:
        return 'presence'
    if open(pa, 'rb').read() == open(pb, 'rb').read():
        return 'same'
    a, b = parse_pos(pa), parse_pos(pb)
    if [(x[0], x[1], x[2]) for x in a] == [(x[0], x[1], x[2]) for x in b]:
        return 'offset-only'
    return 'structural'


def do_merge(work, plan, out_root, results=None):
    """rename whole def dirs from the owning task's scratch root into out_root; verify every scratch
    copy of a def is byte-identical; stamps + check on the merged tree."""
    if results is None:
        results = json.load(open(os.path.join(work, 'par', 'results.json')))
    owner = {}
    copies = {}
    for r in results:
        for n in r['shard']:
            owner[n] = r
        scratch = r['scratch']
        if not os.path.isdir(scratch):
            continue
        for ns, dn, dd in MINT.all_defs(scratch):
            nm = f'{ns}/{dn}' if ns != '_' else dn
            copies.setdefault(nm, []).append((r['tag'], dd))
    nbad = 0
    npos = 0
    for nm, cs in sorted(copies.items()):
        ref = dir_bytes(cs[0][1], skip=('pos',))
        refpos = os.path.join(cs[0][1], 'pos')
        for tag, dd in cs[1:]:
            if dir_bytes(dd, skip=('pos',)) != ref:
                print(f'MERGE-DIFF {nm}: copy in {tag} differs from {cs[0][0]}')
                nbad += 1
            rel = pos_relation(refpos, os.path.join(dd, 'pos'))
            if rel == 'offset-only':
                npos += 1
            elif rel != 'same':
                print(f'MERGE-POS {nm}: copy in {tag} is {rel} vs {cs[0][0]}')
                nbad += 1
    if nbad:
        raise SystemExit(f'merge: {nbad} definitions have non-identical scratch copies')
    print(f'MERGE: cross-copy identity verified for {len(copies)} definitions '
          f'(pos: {npos} offset-only copy differences)', flush=True)
    os.makedirs(out_root, exist_ok=True)
    for finfo in plan['files']:
        for d in finfo['defs']:
            n = d['name']
            r = owner[n]
            src_dir = MINT.def_dir(r['scratch'], n)
            dst = MINT.def_dir(out_root, n)
            if os.path.isdir(dst):
                shutil.rmtree(dst)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            os.rename(src_dir, dst)
    MINT.cmd_stamps(out_root)
    st, db = MINT.cmd_check(out_root)
    print(f'MERGE: tree at {out_root} · stale {len(st)} · doubled {len(db)}', flush=True)
    if st or db:
        raise SystemExit('merged tree check failed')


def do_verify(a, b):
    """recursive byte comparison of two records trees. Prints every differing path; pos files are
    additionally classified (offset-only vs structural). Returns the count of NON-pos differences
    plus structural pos differences — the identity surface (record, deps, modules, stamps) plus
    pos's marks/lines/columns."""
    def tree(root):
        out = {}
        for dp, _, fs in os.walk(root):
            for f in fs:
                p = os.path.join(dp, f)
                b = open(p, 'rb').read()   # a record by its digest: provenance lines (layout, minter) are not identity
                out[os.path.relpath(p, root)] = MINT.record_digest(b) if f == 'record' else sha(b)
        return out
    ta, tb = tree(a), tree(b)
    diffs = [p for p in sorted(set(ta) | set(tb)) if ta.get(p) != tb.get(p)]
    hard = 0
    pos_off = 0
    for p in diffs:
        note = ' (only in A)' if p not in tb else ' (only in B)' if p not in ta else ''
        if os.path.basename(p) == 'pos' and not note:
            rel = pos_relation(os.path.join(a, p), os.path.join(b, p))
            if rel == 'offset-only':
                pos_off += 1
                print(f'POS-OFFSET-DIFF {p}')
                continue
            print(f'DIFF {p} (pos: {rel})')
            hard += 1
            continue
        print(f'DIFF {p}{note}')
        hard += 1
    print(f'VERIFY: {len(ta)} files vs {len(tb)} · {len(diffs)} differ · '
          f'{hard} on the identity surface · {pos_off} pos offset-only')
    return hard


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        return 2
    if a[0] == 'serial':
        work, out_root, builder, jobs = a[1], a[2], a[3], int(a[4])
        files = []
        for spec in a[5:]:
            path, logical = spec.split('=', 1)
            files.append((os.path.abspath(path), logical, os.path.basename(path)))
        rows = do_serial(work, out_root, builder, jobs, files)
        print(f'SERIAL-TOTAL: wall-sum {sum(r["wall"] for r in rows):.1f}s over {len(rows)} files')
        return 0
    if a[0] == 'plan':
        work, outp = a[1], a[2]
        files = []
        sroot = os.path.join(work, 'serial')
        for stem in sorted(os.listdir(sroot)):
            d = os.path.join(sroot, stem)
            meta = json.load(open(os.path.join(d, 'meta.json')))
            files.append(analyze_file(d, meta['logical'], meta['base']))
            print(f"PLAN {meta['logical']}: {len(files[-1]['defs'])} defs · "
                  f"inject {'ok' if files[-1]['inject_at'] is not None else 'NONE'}")
        json.dump(dict(files=files), open(outp, 'w'))
        print(f'PLAN: {sum(len(f["defs"]) for f in files)} defs over {len(files)} files -> {outp}')
        return 0
    if a[0] == 'run':
        work, planp, out_root, builder, jobs = a[1], a[2], a[3], a[4], int(a[5])
        shard_size = int(a[6]) if len(a) > 6 else 128
        plan = json.load(open(planp))
        t0 = time.time()
        do_run(work, plan, out_root, builder, jobs, shard_size)
        print(f'PAR-TOTAL: wall {time.time() - t0:.1f}s')
        return 0
    if a[0] == 'merge':
        work, planp, out_root = a[1], a[2], a[3]
        do_merge(work, json.load(open(planp)), out_root)
        return 0
    if a[0] == 'verify':
        return 1 if do_verify(a[1], a[2]) else 0
    print(__doc__)
    return 2


if __name__ == '__main__':
    sys.exit(main())
