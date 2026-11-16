# Unit 0 measurer: summarise runs/rows.log (written by run.sh) into runs/summary.txt and runs/marginal.txt. Tooling.
# Group = row name with any -rN (interleaved A/B rep) stripped; -warm rows are reported separately and never counted.
# Phase fields: every "<key> <int>" pair after MAIN (vanilla: slurp/split/fold/format-ms; bench: open+spawn/workers/
# merge/format-ms) and WORKER i ... ms m (max over workers per run). Marginal ns/row = (wall_5M - wall_500k) / 4.5M.
import re, sys, statistics, collections, os
here = os.path.dirname(os.path.abspath(__file__)); O = os.path.join(here, 'runs')
rows = collections.OrderedDict()
pat = re.compile(r'ROW (\S+) run(\d+) rc=(\d+) wall_ms=(\d+) maxrss_kb=(\d+)(?: check=(.*?) nul=(\d+))?(.*)$')
for ln in open(os.path.join(O, 'rows.log')):
    m = pat.search(ln)
    if not m: continue
    name, run, rc, wall, rss, chk, nul, rest = m.groups()
    g = re.sub(r'-r\d+$', '', name)
    ph = {}
    if '|' in rest:
        tail = rest.split('|', 1)[1]
        mm = re.search(r'MAIN (.*?)(?:TABLE|$)', tail)
        if mm:
            toks = mm.group(1).split()
            for k, v in zip(toks[0::2], toks[1::2]):
                if re.fullmatch(r'-?\d+', v): ph[k] = int(v)
    # bench rows: per-worker ms from the .out file
    outp = os.path.join(O, f'{name}-{run}.out')
    if os.path.exists(outp):
        wms = [int(x) for x in re.findall(r'^WORKER \d+ rows \d+ blocks \d+ ms (\d+)', open(outp, errors='replace').read(), re.M)]
        if wms: ph['max-worker-ms'] = max(wms)
    rows.setdefault(g, []).append(dict(name=name, run=run, rc=rc, wall=int(wall), rss=int(rss) / 1024, chk=(chk or '').split('(')[0].strip() or 'n/a', chkfull=chk, nul=nul, ph=ph, log=f'runs/{name}-{run}.err'))
med = lambda xs: statistics.median(xs)
out = []
walls = {}
folds = {}
for g, rs in rows.items():
    ws = [r['wall'] for r in rs]
    phk = sorted({k for r in rs for k in r['ph']})
    phs = ' '.join(f"{k}={med([r['ph'][k] for r in rs if k in r['ph']]):g}" for k in phk if k != 'rows')
    if len(rs) == 1: logs = rs[0]['log']
    elif len({r['name'] for r in rs}) > 1: logs = f"runs/{g}-r{{1..{len(rs)}}}-1.err"
    else: logs = f"runs/{g}-{{1..{len(rs)}}}.err"
    out.append(f"{g:44s} n={len(rs)} med={med(ws):8.0f} ms min={min(ws):7d} max={max(ws):7d} maxrss={med([r['rss'] for r in rs]):7.1f} MiB rc={sorted({r['rc'] for r in rs})} check={sorted({r['chk'] for r in rs})} nul={sorted({r['nul'] for r in rs})} | {phs} | {logs}")
    if not g.endswith('-warm') and all(r['rc'] == '0' for r in rs): walls[g] = (med(ws), len(rs))
    if g.endswith('-warm') and all(r['rc'] == '0' for r in rs): walls.setdefault(g[:-5], (med(ws), len(rs)))
    fo = [r['ph']['fold-ms'] for r in rs if 'fold-ms' in r['ph']]
    if g.endswith('-v500k') or g.endswith('-v500k-stk') or g.endswith('-v500k-best'):
        if fo: folds[g] = med(fo)
open(os.path.join(O, 'summary.txt'), 'w').write('\n'.join(out) + '\n')
mg = []
alias = {'vanilla-1w-v500k-stk': 'vanilla-1w-v500k'}
w2 = {alias.get(k, k): v for k, v in walls.items()}
for k, (v5, n5) in w2.items():
    m = re.fullmatch(r'(.+)-m5(-.*)?', k)
    if not m: continue
    k500 = f"{m.group(1)}-v500k{m.group(2) or ''}"; k1 = f"{m.group(1)}-v1k{m.group(2) or ''}"
    if k500 in w2:
        v500 = w2[k500][0]; v1 = w2.get(k1, (None,))[0]
        mg.append(f"{m.group(1)+(m.group(2) or ''):40s} v1k={v1 if v1 is None else int(v1)}ms v500k={int(v500)}ms(n={w2[k500][1]}) m5={int(v5)}ms(n={n5})  marginal={(v5 - v500) * 1e6 / 4.5e6:.1f} ns/row")
mg.append('# 5M failed (slab ceiling) or absent: substitute per-row figures at 500k -- (wall_500k - wall_1k)/499,000 and fold-ms/500,000')
for k, (v500, n500) in w2.items():
    m = re.fullmatch(r'(.+)-v500k(-.*)?', k)
    if not m: continue
    base = m.group(1)
    if f"{base}-m5" in w2: continue
    k1 = f"{base}-v1k"; v1 = w2.get(k1)
    f = folds.get(k) or folds.get(k + '-stk') or folds.get({'vanilla-1w-v500k': 'vanilla-1w-v500k-stk'}.get(k, k))
    mg.append(f"{k:40s} v1k={int(v1[0]) if v1 else None}ms(n={v1[1] if v1 else 0}) v500k={int(v500)}ms(n={n500})  (500k-1k)/row={(v500 - v1[0]) * 1e6 / 499000 if v1 else float('nan'):.0f} ns  fold/row={f * 1e6 / 500000 if f else float('nan'):.0f} ns")
open(os.path.join(O, 'marginal.txt'), 'w').write('\n'.join(mg) + '\n')
print('\n'.join(out)); print('---'); print('\n'.join(mg))
