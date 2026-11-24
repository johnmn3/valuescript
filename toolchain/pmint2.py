#!/usr/bin/env python3
"""pmint2.py — the ROUND-2 PARALLEL RECORDS MINT (acceleration lane C, round 2).

PRODUCTION COPY (accel-wiring lane, 2026-10-23): lane C round 2's driver, copied from
docs/port-gap-closure/coordination/data/accel-parallel-mint-2/pmint2.py (the lane evidence, frozen) with
ONE change — the round-1 pmint it imports defaults to its sibling here in vs/toolchain (the
PMINT2_PMINT_PATH override is preserved). Driven in production by vs/toolchain/mint-records, which makes
this the default mint path; the serial path remains as the named fallback and reference checker.

Round 1 (pmint.py) parallelized the forms and multiplied everything
around them: Σ session work 1,001.8 s to save 121 s of wall (universe).
Round 2 pays each cost once, by construction, and prints the proof:

  1. BOOT ONCE-PER-BUILDER: workers launch on the digest-keyed .cwasm
     builder cache (Lane A's machinery, vs/toolchain/session-start.py):
     `wasmtime compile` once per builder sha256 (9.6 s), then every
     worker start is 0.42 s cold or warm (measured; the .wasm start is
     10.24 s in a fresh HOME). Cache: <work>/cache/builder-<sha>.cwasm.
  2. COMPILE ~ONCE: the schedule is an optimized PARTITION, not fixed
     shards. Per file, defs are assigned to workers by a DP over the
     records' own kind-1/2 dependency rows minimizing predicted wall:
     contiguous source ranges (kind-1/2 edges point backward, so a
     range's compile set is the union of its defs' reach sets — the DP
     cost is that union's size, in seconds via the serial leg's
     measured per-file rate). Every def is OWNED by exactly one worker
     (printed proof: owned sets are pairwise disjoint and sum to the
     universe); a worker compiles its owned defs' closure — the
     residual duplication is the partition optimum, measured per file
     in the plan (round 1: 1.95x universe / 2.15x core; the DP optimum
     at the chosen task counts: see plan2 output).
     NOTE (probe verdicts, accel-parallel-mint-2 STATUS): installing
     the complement cannot seed compilation (inst is link state, not
     analyzer vars; declare-only deps compile by-name and change
     bytes), and sessions do not resume state from a prior dump — so
     ~1.0x duplication is unreachable without a compiler/session
     change; the partition optimum is the honest floor for this layer.
  3. TAIL IN PARALLEL: merge's cross-copy verification, per-def
     renames and per-def stamps are independent per definition —
     thread-pooled. `records.py check` stays serial (the reference
     implementation; a read-only scan) and is NAMED as part of the
     serial remainder, with its measured time.

Byte-identity discipline is round 1's: workers compile blanked files
(line-exact) with the all-names declare injected; the merge verifies
every scratch copy of a def byte-identical (pos: same or offset-only)
— with ONE named exception: if the only disagreeing def is the known
prefix-sensitive cid def (vs.analyzer/mx-fn-value, a compiler defect
owned by the queued CID lane), the OWNER's copy wins and the merge
prints the exception. Any other disagreement fails the merge, exactly
as round 1. `verify` is round 1's own comparison, reused.

Commands:
  serial2 <work> <out-root> <builder> <jobs> <src=logical> [...]
  plan2   <work> <jobs> <plan2.json>          (needs <work>/serial dumps
                                               + serial-rows.json)
  run2    <work> <plan2.json> <out-root> <builder> <jobs>
  merge2  <work> <plan2.json> <out-root>
  verify  <rootA> <rootB>
Stdlib only. Changes no .vs source and no records machinery: it
imports pmint.py (round 1) and, through it, records.py (the L1
machinery's production copy) read-only.
"""
import hashlib
import importlib.util
import io
import json
import os
import shutil
import subprocess
import sys
import time
import contextlib
from concurrent.futures import ThreadPoolExecutor

sys.dont_write_bytecode = True   # loaded by path like the other toolchain tools: leave no __pycache__

HERE = os.path.dirname(os.path.abspath(__file__))


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


_PMINT = os.environ.get('PMINT2_PMINT_PATH') or \
    os.path.join(HERE, 'pmint.py')
P = _load('pmint', _PMINT)
MINT = P.MINT

WFLAGS = ['-W', 'threads=y', '-W', 'shared-memory=y', '-W', 'exceptions=y',
          '-W', 'max-wasm-stack=67108864']
KNOWN_CID_DEFS = {'vs.analyzer/mx-fn-value'}


def sha_file(p):
    h = hashlib.sha256()
    with open(p, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            h.update(chunk)
    return h.hexdigest()


# ── the precompiled builder (Lane A's recipe) ─────────────────────────
def ensure_cwasm(cache, builder):
    """(path, build_seconds) — digest-keyed .cwasm for the builder."""
    os.makedirs(cache, exist_ok=True)
    out = os.path.join(cache, f'builder-{sha_file(builder)}.cwasm')
    if os.path.exists(out):
        return out, 0.0
    tmp = out + f'.tmp-{os.getpid()}'
    t0 = time.time()
    rc = subprocess.run(['wasmtime', 'compile'] + WFLAGS + [builder, '-o', tmp]).returncode
    if rc != 0:
        raise SystemExit(f'wasmtime compile of builder failed rc={rc}')
    os.rename(tmp, out)
    return out, time.time() - t0


def run_session2(builder_path, sdir, stem, precompiled):
    cmd = ['wasmtime', 'run'] + WFLAGS + \
        (['--allow-precompiled'] if precompiled else []) + \
        ['--dir', sdir + '::/', builder_path, 'session', stem]
    t0 = time.time()
    with open(os.path.join(sdir, 'in.txt'), 'rb') as fin, \
            open(os.path.join(sdir, 'ses.out'), 'wb') as fout, \
            open(os.path.join(sdir, 'ses.err'), 'wb') as ferr:
        rc = subprocess.run(cmd, stdin=fin, stdout=fout, stderr=ferr, cwd=sdir).returncode
    return rc, time.time() - t0


# ── whole-file sessions, file-parallel (mint-records' default since 2026-11-22) ──
def do_files(work, out_root, builder, jobs, files, prev_walls=None):
    """THE FILE-PARALLEL MINT: the serial reference's own unit — one whole-file session per file, the
    same bytes in, the same session — run `jobs` at a time on the precompiled builder, longest first
    (LPT list scheduling by the previous mint's per-file wall, else by source size). A file's session
    reads only the builder and that file, so its records cannot depend on what runs beside it: the
    tree is the serial tree by construction (and verified so against it, 2026-11-22, build-as-library.md).
    Writes, stamps and checks exactly as do_serial; the session dumps land in <work>/serial/<stem>
    (the reference layout plan2 reads). Returns per-file rows; each row's `jobs` says how contended
    its wall was."""
    cwasm, built_s = ensure_cwasm(os.path.join(work, 'cache'), builder)
    print(f'FILES builder: {cwasm} (precompile {built_s:.1f}s, once per builder sha)', flush=True)
    prev_walls = prev_walls or {}
    order = sorted(files, key=lambda f: (-prev_walls.get(f[1], 0.0), -os.path.getsize(f[0])))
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
        open(os.path.join(d, 'in.txt'), 'wb').write(P.load_in_txt(base))
        rc, wall = run_session2(cwasm, d, stem, True)
        r = dict(file=logical, rc=rc, wall=wall, errors=P.count_rows(d, 'E'), dir=d, jobs=jobs)
        rows.append(r)
        print(f"FILES {logical}: rc {rc} · session {wall:.1f}s · E {r['errors']}", flush=True)
        return r

    t0 = time.time()
    with ThreadPoolExecutor(max_workers=jobs) as ex:
        list(ex.map(one, order))
    sessions_s = time.time() - t0
    bad = [r['file'] for r in rows if r['rc'] != 0 or r['errors'] != 0]
    if bad:
        raise SystemExit(f'file sessions failed: {bad}')
    t0 = time.time()
    for srcpath, logical, base in files:
        stem = base[:-3] if base.endswith('.vs') else base
        d = os.path.join(sroot, stem)
        MINT.cmd_write(d, os.path.join(d, 'ses.out'), out_root, [f'1={logical}:{base}'])
    MINT.cmd_stamps(out_root)
    st, db = MINT.cmd_check(out_root)
    print(f'FILES: sessions {sessions_s:.1f}s wall ({sum(r["wall"] for r in rows):.1f}s summed, '
          f'jobs {jobs}) · write+stamps+check {time.time() - t0:.1f}s', flush=True)
    if st or db:
        raise SystemExit('file-parallel tree check failed')
    return rows


# ── serial control (round 1's own do_serial; rows persisted for plan2) ──
def do_serial2(work, out_root, builder, jobs, files):
    rows = P.do_serial(work, out_root, builder, jobs, files)
    json.dump(rows, open(os.path.join(work, 'serial-rows.json'), 'w'), indent=1)
    return rows


# ── planner ───────────────────────────────────────────────────────────
def reaches(names, deps12):
    """reach[i] = bitset of def i's transitive in-file kind-1/2 closure (itself included).
    Most edges point backward in source order, so one in-order pass settles them; a SELF edge
    (a recursive def's row names itself — vs.macros/defn-core under the CP16 builder) and a
    FORWARD edge (a def calling a later, declared one) do not: the old one-pass form indexed
    reach[] past its end on them (IndexError, the 2026-11-22 incremental re-mint). Self edges
    add nothing; forward edges are settled by re-passing until no set grows (a fixpoint — the
    same closure closure_of() computes for run2's compile sets)."""
    idx = {n: i for i, n in enumerate(names)}
    reach = [1 << i for i in range(len(names))]
    edges = [[idx[d] for d in deps12[n] if idx[d] != i] for i, n in enumerate(names)]
    changed = True
    while changed:
        changed = False
        for i, ds in enumerate(edges):
            bits = reach[i]
            for j in ds:
                bits |= reach[j]
            if bits != reach[i]:
                reach[i] = bits
                changed = True
    return reach


def components(names, deps12):
    parent = {n: n for n in names}

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for n in names:
        for d in deps12[n]:
            if d in parent:
                ra, rb = find(n), find(d)
                if ra != rb:
                    parent[ra] = rb
    from collections import Counter
    return Counter(find(n) for n in names)


def cand_costs(reach, n, cand, rate, parse_s, boot_s):
    """{(a, b): predicted seconds} for the range [cand[a], cand[b]) —
    boot + parse + rate x |union of reach over the range|."""
    m = len(cand)
    ccost = {}
    for a in range(m):
        bits = 0
        for b in range(a + 1, m + 1):
            hi = cand[b] if b < m else n
            lo = cand[a]
            start = cand[b - 1] if b - 1 > a else lo
            for i in range(start, hi):
                bits |= reach[i]
            ccost[(a, b)] = boot_s + parse_s + rate * bits.bit_count()
    return ccost


def dp_partition(n, k, cand, ccost):
    """min (max, sum) contiguous k-partition over candidate boundaries.
    Returns (parts, max_s, sum_s) with parts tiling [0, n)."""
    m = len(cand)
    if k == 1:
        c = ccost[(0, m)]
        return [(0, n)], c, c
    INF = float('inf')
    layers = []
    prev = [(INF, INF, -1)] * (m + 1)
    for b in range(1, m + 1):
        c = ccost[(0, b)]
        prev[b] = (c, c, 0)
    layers.append(prev)
    for _p in range(2, k + 1):
        cur = [(INF, INF, -1)] * (m + 1)
        for b in range(1, m + 1):
            for a in range(1, b):
                if layers[-1][a][0] == INF:
                    continue
                c = ccost[(a, b)]
                cand_v = (max(layers[-1][a][0], c), layers[-1][a][1] + c)
                if cand_v < (cur[b][0], cur[b][1]):
                    cur[b] = (cand_v[0], cand_v[1], a)
        layers.append(cur)
    top = layers[-1][m]
    parts = []
    b = m
    for li in range(len(layers) - 1, -1, -1):
        a = layers[li][b][2]
        lo = cand[a] if a < m else n
        hi = cand[b] if b < m else n
        parts.append((lo, hi))
        b = a
    return list(reversed(parts)), top[0], top[1]


def plan_file(finfo, rate, parse_s, boot_s, kmax=10):
    """-> dict(tasks=[{owned, set_size, pred_s}], dp={k: (max_s, sum_s)})"""
    names = [d['name'] for d in finfo['defs']]
    n = len(names)
    inset = set(names)
    deps12 = {d['name']: [x for x in d['deps12'] if x in inset] for d in finfo['defs']}
    reach = reaches(names, deps12)
    comps = components(names, deps12)
    comp_starts = set()
    seen_roots = set()
    # candidate boundaries: component starts (in source order) + stride
    root_of = {}
    parent = {nm: nm for nm in names}

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for nm in names:
        for d in deps12[nm]:
            ra, rb = find(nm), find(d)
            if ra != rb:
                parent[ra] = rb
    prev_root = None
    for i, nm in enumerate(names):
        r = find(nm)
        if r != prev_root:
            comp_starts.add(i)
            prev_root = r
    stride = max(1, n // 160)
    cand = sorted(set([0] + [i for i in range(0, n, stride)] + list(comp_starts)))
    if cand[-1] >= n:
        cand = [c for c in cand if c < n]

    def setsize(lo, hi):
        bits = 0
        for i in range(lo, hi):
            bits |= reach[i]
        return bits.bit_count()

    def costfn(lo, hi):
        return boot_s + parse_s + rate * setsize(lo, hi)

    ccost = cand_costs(reach, n, cand, rate, parse_s, boot_s)
    dp = {}
    chosen = {}
    for k in range(1, min(kmax, max(1, n // 8)) + 1):
        parts, mx, sm = dp_partition(n, k, cand, ccost)
        dp[k] = (mx, sm)
        chosen[k] = parts
    return names, deps12, reach, dp, chosen, setsize, costfn, comps


def lpt_makespan(task_secs, jobs):
    loads = [0.0] * jobs
    for s in sorted(task_secs, reverse=True):
        i = loads.index(min(loads))
        loads[i] += s
    return max(loads)


def do_plan2(work, jobs, outp):
    rows = {r['file']: r for r in json.load(open(os.path.join(work, 'serial-rows.json')))}
    finfos = []
    sroot = os.path.join(work, 'serial')
    for stem in sorted(os.listdir(sroot)):
        d = os.path.join(sroot, stem)
        meta = json.load(open(os.path.join(d, 'meta.json')))
        finfos.append(P.analyze_file(d, meta['logical'], meta['base']))
    # per-task boot on the .cwasm builder: 0.42 s measured by probe1 on this
    # builder/server (cold and warm). The parse probes below run on the .wasm
    # builder in the run's (by then warm) HOME, so parse_s carries ~one warm
    # .wasm boot inside it; the double-count is ~0.5 s/task, immaterial to
    # the partition choice, and noted here rather than hidden.
    boot_s = 0.42
    # parse probes: all-blanked sessions, 4-wide, on the serial builder posture
    probe_root = os.path.join(work, 'parseprobe')
    os.makedirs(probe_root, exist_ok=True)

    def probe(finfo):
        d = os.path.join(probe_root, finfo['stem'])
        os.makedirs(d, exist_ok=True)
        src, _ = P.blanked_file(finfo, set(), os.path.join(sroot, finfo['stem']))
        open(os.path.join(d, finfo['base']), 'wb').write(src)
        open(os.path.join(d, 'in.txt'), 'wb').write(P.load_in_txt(finfo['base']))
        # builder path: recover from serial rows? the serial leg's builder is a
        # run2 argument; plan2 runs before it is known — use any valuescript.wasm
        # recorded in work/builder.txt (written by serial2 invocation in main).
        b = open(os.path.join(work, 'builder.txt')).read().strip()
        _rc, wall = P.run_session(b, d, finfo['stem'])
        return finfo['source'], wall

    parse_s = {}
    with ThreadPoolExecutor(max_workers=4) as ex:
        for src_name, wall in ex.map(probe, finfos):
            parse_s[src_name] = wall
    files_out = []
    per_file = {}
    rate_factor = float(os.environ.get('PMINT2_RATE_FACTOR', '1.0'))
    for finfo in finfos:
        n = len(finfo['defs'])
        swall = rows[finfo['source']]['wall']
        rate = rate_factor * max(0.0, (swall - parse_s[finfo['source']])) / max(1, n)
        names, deps12, reach, dp, chosen, setsize, costfn, comps = \
            plan_file(finfo, rate, parse_s[finfo['source']], boot_s)
        per_file[finfo['source']] = dict(finfo=finfo, names=names, deps12=deps12,
                                        reach=reach, dp=dp, chosen=chosen,
                                        setsize=setsize, costfn=costfn, rate=rate,
                                        comps=comps, k=1)
        files_out.append(finfo)
        print(f"PLAN2 {finfo['source']}: {n} defs · serial {swall:.1f}s · "
              f"parse {parse_s[finfo['source']]:.1f}s · rate {rate * 1000:.1f} ms/def · "
              f"components {len(comps)} (giant {max(comps.values())})", flush=True)
        for k in sorted(dp):
            print(f"PLAN2   k={k}: pred max {dp[k][0]:.1f}s · sum {dp[k][1]:.1f}s", flush=True)
    # global k selection: beam search over per-file task counts, scored by
    # the LPT-scheduled predicted makespan. (A greedy single-bump search
    # stalls: from (core=2, rest=1) no single split improves the LPT
    # packing, though joint splits do — rehearsal plan, Oct 22.)
    order_names = [f['source'] for f in files_out]

    def preds_for(state):
        secs = []
        for src_name, k in zip(order_names, state):
            pf = per_file[src_name]
            for (lo, hi) in pf['chosen'][k]:
                secs.append(pf['costfn'](lo, hi))
        return secs

    start = tuple(1 for _ in order_names)
    best_state, best_ms = start, lpt_makespan(preds_for(start), jobs)
    beam = [(best_ms, start)]
    seen = {start}
    while beam:
        nxt = []
        for _ms, state in beam:
            if sum(state) >= 44:
                continue
            for i, src_name in enumerate(order_names):
                if state[i] + 1 in per_file[src_name]['dp']:
                    ns = state[:i] + (state[i] + 1,) + state[i + 1:]
                    if ns not in seen:
                        seen.add(ns)
                        nxt.append((lpt_makespan(preds_for(ns), jobs), ns))
        if not nxt:
            break
        nxt.sort(key=lambda t: (t[0], t[1]))
        beam = nxt[:10]
        if beam[0][0] < best_ms - 0.25:
            best_ms, best_state = beam[0]
        else:
            break
    for src_name, k in zip(order_names, best_state):
        per_file[src_name]['k'] = k
    cur_ms = best_ms
    print(f'PLAN2 selection: k per file '
          f'{ {s.split("/")[-1]: k for s, k in zip(order_names, best_state)} } · '
          f'predicted makespan {cur_ms:.1f}s', flush=True)
    plan = dict(files=[], jobs=jobs, boot_s=boot_s)
    tot_owned = 0
    tot_compiled = 0
    for finfo in files_out:
        pf = per_file[finfo['source']]
        tasks = []
        for (lo, hi) in pf['chosen'][pf['k']]:
            owned = pf['names'][lo:hi]
            tasks.append(dict(owned=owned, set_size=pf['setsize'](lo, hi),
                              pred_s=round(pf['costfn'](lo, hi), 2)))
            tot_owned += len(owned)
            tot_compiled += pf['setsize'](lo, hi)
        entry = dict(finfo)   # full analyze_file record (forms, inject_at, …)
        entry.update(rate=pf['rate'], parse_s=parse_s[finfo['source']], tasks=tasks)
        plan['files'].append(entry)
        print(f"PLAN2 {finfo['source']}: k={pf['k']} · owned {sum(len(t['owned']) for t in tasks)} · "
              f"compiled {sum(t['set_size'] for t in tasks)}", flush=True)
    plan['totals'] = dict(owned=tot_owned, compiled=tot_compiled,
                          pred_makespan_s=round(cur_ms, 1))
    print(f"PLAN2 PROOF: owned sets sum to {tot_owned} defs, pairwise disjoint by "
          f"construction (contiguous ranges tile each file's source order); "
          f"total compiled {tot_compiled} ({tot_compiled / max(1, tot_owned):.2f}x); "
          f"predicted makespan {cur_ms:.1f}s on {jobs} jobs", flush=True)
    json.dump(plan, open(outp, 'w'))
    return plan


# ── parallel run ──────────────────────────────────────────────────────
def closure_of(deps12, seed):
    seen = set(seed)
    stack = list(seed)
    while stack:
        for x in deps12.get(stack.pop(), []):
            if x not in seen:
                seen.add(x)
                stack.append(x)
    return seen


def do_run2(work, plan, out_root, builder, jobs):
    cache = os.path.join(work, 'cache')
    cwasm, built_s = ensure_cwasm(cache, builder)
    print(f'RUN2 builder: {cwasm} (precompile {built_s:.1f}s, once per builder sha)',
          flush=True)
    proot = os.path.join(work, 'par2')
    os.makedirs(proot, exist_ok=True)
    tasks = []
    for fi, f in enumerate(plan['files']):
        inset = {d['name'] for d in f['defs']}
        deps12 = {d['name']: [x for x in d['deps12'] if x in inset] for d in f['defs']}
        order = {d['name']: i for i, d in enumerate(f['defs'])}
        finfo = f   # the full analyze_file record stored by plan2
        for ti, t in enumerate(f['tasks']):
            cset = sorted(closure_of(deps12, t['owned']), key=lambda n: order[n])
            assert len(cset) == t['set_size'], (f['source'], len(cset), t['set_size'])
            tasks.append((fi, ti, finfo, t['owned'], cset))
    # longest predicted first — the LPT order plan2's makespan assumes (file order put core and
    # macros, the two longest tasks, behind four short ones: measured 2026-11-22)
    tasks.sort(key=lambda x: -plan['files'][x[0]]['tasks'][x[1]]['pred_s'])
    print(f"RUN2: {len(tasks)} tasks over {len(plan['files'])} files · jobs {jobs} · "
          f"compiled {sum(len(t[4]) for t in tasks)} defs", flush=True)
    results = []

    def one(task):
        fi, ti, finfo, owned, cset = task
        tag = f'f{fi}t{ti}'
        d = os.path.join(proot, tag)
        sdir = os.path.join(d, 'ses')
        os.makedirs(sdir, exist_ok=True)
        src = P.blanked_file(finfo, set(cset),
                             os.path.join(work, 'serial', finfo['stem']))[0]
        open(os.path.join(sdir, finfo['base']), 'wb').write(src)
        open(os.path.join(sdir, 'in.txt'), 'wb').write(P.load_in_txt(finfo['base']))
        rc, wall = run_session2(cwasm, sdir, finfo['stem'], True)
        errs = P.count_rows(sdir, 'E')
        scratch = os.path.join(d, 'root')
        wwall = 0.0
        if rc == 0 and errs == 0:
            t0 = time.time()
            with contextlib.redirect_stdout(io.StringIO()):
                MINT.cmd_write(sdir, os.path.join(sdir, 'ses.out'), scratch,
                               [f"1={finfo['source']}:{finfo['base']}"])
            wwall = time.time() - t0
        r = dict(tag=tag, file=finfo['source'], shard=owned, set=cset, rc=rc,
                 wall=wall, write_wall=wwall, errors=errs, scratch=scratch)
        results.append(r)
        print(f"RUN2 {tag} {finfo['source']} owned {len(owned)}+closure "
              f"{len(cset) - len(owned)}: rc {rc} · session {wall:.1f}s · "
              f"write {wwall:.1f}s · E {errs}", flush=True)
        return r

    with ThreadPoolExecutor(max_workers=jobs) as ex:
        list(ex.map(one, tasks))
    bad = [r for r in results if r['rc'] != 0 or r['errors'] != 0]
    if bad:
        raise SystemExit(f"{len(bad)} worker sessions failed: {[r['tag'] for r in bad]}")
    json.dump(results, open(os.path.join(proot, 'results.json'), 'w'), indent=1)
    do_merge2(work, plan, out_root, results)
    return results


# ── parallel merge ────────────────────────────────────────────────────
def do_merge2(work, plan, out_root, results=None):
    if results is None:
        results = json.load(open(os.path.join(work, 'par2', 'results.json')))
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
    # ── cross-copy verification, per def in parallel ──
    t0 = time.time()

    def check_copy(item):
        nm, cs = item
        ref = P.dir_bytes(cs[0][1], skip=('pos',))
        refpos = os.path.join(cs[0][1], 'pos')
        diffs, posbad, npos = [], [], 0
        for tag, dd in cs[1:]:
            if P.dir_bytes(dd, skip=('pos',)) != ref:
                diffs.append(tag)
            rel = P.pos_relation(refpos, os.path.join(dd, 'pos'))
            if rel == 'offset-only':
                npos += 1
            elif rel != 'same':
                posbad.append((tag, rel))
        return nm, diffs, posbad, npos

    disagree = {}
    npos_tot = 0
    with ThreadPoolExecutor(max_workers=8) as ex:
        for nm, diffs, posbad, npos in ex.map(check_copy, sorted(copies.items())):
            npos_tot += npos
            if diffs or posbad:
                disagree[nm] = (diffs, posbad)
    verify_s = time.time() - t0
    unexpected = {n: v for n, v in disagree.items() if n not in KNOWN_CID_DEFS}
    if unexpected:
        raise SystemExit(f'merge2: {len(unexpected)} definitions have non-identical '
                         f'scratch copies beyond the known cid def: {sorted(unexpected)}')
    for nm in sorted(disagree):
        print(f'MERGE2-CID {nm}: copies disagree (known prefix-sensitive cid def) — '
              f'owner copy wins', flush=True)
    print(f'MERGE2: cross-copy identity verified for {len(copies)} definitions '
          f'({npos_tot} pos offset-only) in {verify_s:.1f}s', flush=True)
    # ── renames, per def in parallel ──
    t0 = time.time()
    os.makedirs(out_root, exist_ok=True)
    all_defs = [d['name'] for f in plan['files'] for d in f['defs']]

    snap = MINT.snapshot(out_root)   # the tree before the merge: mark_divergence reads it

    def rename_one(n):
        r = owner[n]
        src_dir = MINT.def_dir(r['scratch'], n)
        dst = MINT.def_dir(out_root, n)
        rp = os.path.join(dst, 'record')
        old = open(rp, 'rb').read().decode('latin1') if os.path.exists(rp) else None
        if os.path.isdir(dst):
            shutil.rmtree(dst)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        os.rename(src_dir, dst)
        if old is not None:   # the early cutoff across the merge: an unchanged output keeps its minter (records.py)
            MINT.carry_provenance(dst, old)

    with ThreadPoolExecutor(max_workers=8) as ex:
        list(ex.map(rename_one, all_defs))
    marked = MINT.mark_divergence(out_root, snap, all_defs, os.environ.get(MINT.MINTER_ENV))
    print(f'MERGE2: diverged {len(marked)}', flush=True)
    rename_s = time.time() - t0
    # ── stamps, per def in parallel (stamp_all is per-def independent:
    #    reads dep records — final post-rename — writes only its own dir) ──
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=8) as ex:
        with contextlib.redirect_stdout(io.StringIO()):
            list(ex.map(lambda n: MINT.stamp_all(out_root, [n]), all_defs))
    stamps_s = time.time() - t0
    n_stamps = 0
    for _, _, d in MINT.all_defs(out_root):
        bd = os.path.join(d, 'built')
        if os.path.isdir(bd):
            n_stamps += len(os.listdir(bd))
    print(f'MERGE2: {n_stamps} stamps over {len(all_defs)} definitions in {stamps_s:.1f}s',
          flush=True)
    # ── check: serial, the reference implementation (named remainder) ──
    t0 = time.time()
    st, db = MINT.cmd_check(out_root)
    check_s = time.time() - t0
    print(f'MERGE2: renames {rename_s:.1f}s · stamps {stamps_s:.1f}s · check (serial) '
          f'{check_s:.1f}s · tree at {out_root} · stale {len(st)} · doubled {len(db)}',
          flush=True)
    if st or db:
        raise SystemExit('merged tree check failed')


def main():
    a = sys.argv[1:]
    if not a:
        print(__doc__)
        return 2
    if a[0] == 'serial2':
        work, out_root, builder, jobs = a[1], a[2], a[3], int(a[4])
        os.makedirs(work, exist_ok=True)
        open(os.path.join(work, 'builder.txt'), 'w').write(builder)
        files = []
        for spec in a[5:]:
            path, logical = spec.split('=', 1)
            files.append((os.path.abspath(path), logical, os.path.basename(path)))
        rows = do_serial2(work, out_root, builder, jobs, files)
        print(f'SERIAL2-TOTAL: wall-sum {sum(r["wall"] for r in rows):.1f}s over '
              f'{len(rows)} files')
        return 0
    if a[0] == 'plan2':
        work, jobs, outp = a[1], int(a[2]), a[3]
        do_plan2(work, jobs, outp)
        return 0
    if a[0] == 'run2':
        work, planp, out_root, builder, jobs = a[1], a[2], a[3], a[4], int(a[5])
        plan = json.load(open(planp))
        t0 = time.time()
        do_run2(work, plan, out_root, builder, jobs)
        print(f'RUN2-TOTAL: wall {time.time() - t0:.1f}s')
        return 0
    if a[0] == 'merge2':
        work, planp, out_root = a[1], a[2], a[3]
        do_merge2(work, json.load(open(planp)), out_root)
        return 0
    if a[0] == 'verify':
        return 1 if P.do_verify(a[1], a[2]) else 0
    print(__doc__)
    return 2


if __name__ == '__main__':
    sys.exit(main())
