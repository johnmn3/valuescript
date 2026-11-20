#!/usr/bin/env python3
# ndefn.py — ndefn.sh's steps: texts (each named defn's new text, and HEAD's when HEAD has it) · bodies (the controls,
# then the port's K lines) · diff (the scratch root against the tree) · install (copy the changed record directories).
import filecmp, importlib.util, os, re, shutil, subprocess, sys

def records(VS):
    spec = importlib.util.spec_from_file_location('records', VS + '/toolchain/records.py')
    R = importlib.util.module_from_spec(spec); spec.loader.exec_module(R); return R

def texts(VS, K, port, *want):
    ctl = []; edit = []; nc = []; it = iter(want); allm = False
    for w in it:
        if w == '--control': ctl.append(next(it))
        elif w == '--nocontrol': nc.append(next(it)); edit.append(nc[-1])
        elif w == '--all': allm = True
        else: edit.append(w)
    new = open(VS + '/' + port, 'rb').read()
    # the base the edits are read against: HEAD, or NDEFN_BASE (a commit) when the edited port is already committed
    base = os.environ.get('NDEFN_BASE', 'HEAD')
    old = subprocess.run(['git', '-C', VS, 'show', base + ':' + port], capture_output=True, check=True).stdout
    sp = [tuple(map(int, l.split())) for l in open(K + '/defns')]
    names = [re.match(rb'\(wasm/defn-?\s+([^\s\[{]+)', new[a:b].lstrip()).group(1).decode() for a, b in sp]
    open(K + '/names', 'w').write('\n'.join(names) + '\n')
    first = lambda k: new[sp[k][0]:new.index(b'\n', sp[k][0])]   # a defn's opening line
    def head_at(k):
        # where the base has defn k: its opening line, else (its parameters changed) the line naming it — `(wasm/defn- <name> `
        f = first(k)
        if f in old: return old.index(f)
        m = re.match(rb'(\s*\(wasm/defn-?\s+[^\s\[{]+\s)', f)
        return old.find(m.group(1)) if m else -1
    jobs = []
    if allm:
        # every defn of the port: the index space moved (an import added, a defn removed), so no HEAD text can be a control
        for i, dn in enumerate(names):
            a, b = sp[i]
            open('%s/t-%d-new.vs' % (K, i), 'wb').write(b'[' + new[a:b] + b'\n]')
            jobs.append('%d %s all' % (i, dn))
        open(K + '/jobs', 'w').write('\n'.join(jobs) + '\n'); print('all', len(names), 'defns'); return
    for dn in edit + ctl:
        i = names.index(dn); a, b = sp[i]; t = new[a:b]; mode = 'control' if dn in ctl else 'edit'
        open('%s/t-%d-new.vs' % (K, i), 'wb').write(b'[' + t + b'\n]')
        if mode == 'edit':
            # --nocontrol: an edited defn whose base text no longer encodes under the new context (a callee's parameters
            # changed); the other defns' controls show the index space held
            if dn in nc: mode = 'nocontrol'
            elif head_at(i) < 0: mode = 'new'
            else:
                # the base's text of the defn: its opening line through the start of the next defn the base also has (the
                # text between two defns is comments, which the reader drops); the port's last: through the module's close
                oa = head_at(i); j = i + 1
                while j < len(sp) and head_at(j) < 0: j += 1
                ob = head_at(j) if j < len(sp) else old.index(b'\n     )', oa)
                open('%s/t-%d-old.vs' % (K, i), 'wb').write(b'[' + old[oa:ob] + b'\n]')
        jobs.append('%d %s %s' % (i, dn, mode))
        print('defn', dn, 'index', i, 'of', len(sp), mode, '· new text', len(t), 'B')
    open(K + '/jobs', 'w').write('\n'.join(jobs) + '\n')

def kline(p):
    l = [x for x in open(p) if x.startswith('K ')]
    assert l, 'encode wrote no K line: ' + p
    return l[0].rstrip('\n').split(' ', 3)[3]

def bodies(VS, K, ns):
    R = records(VS); names = open(K + '/names').read().split(); newb = {}
    for j in open(K + '/jobs').read().split('\n'):
        if not j: continue
        i, dn, mode = j.split(); i = int(i)
        tp = os.path.join(VS, 'records', R.esc(ns), R.esc(dn), 'k1.body')
        nb = kline('%s/enc-%d.out' % (K, i))
        if mode in ('all', 'nocontrol'):
            if mode == 'nocontrol':
                assert os.path.exists(tp), dn + ': --nocontrol names a defn the tree has no record of'
                print('NOCONTROL %s: new body %d B' % (dn, len(nb) // 2))
            newb[dn] = nb; continue
        if mode == 'new':
            assert not os.path.exists(tp), dn + ' has a tree record but HEAD has no such defn'
            print('NEW %s: body %d B' % (dn, len(nb) // 2)); newb[dn] = nb; continue
        tree = open(tp, 'rb').read().hex()
        if mode == 'control':
            print('CONTROL (unedited) %s: its text under the new context == tree k1.body: %s (%d B)' % (dn, nb == tree, len(tree) // 2))
            assert nb == tree, 'CONTROL FAILED for ' + dn; continue
        ob = kline('%s/enc-%d-old.out' % (K, i))
        print('CONTROL %s: HEAD text under the new context == tree k1.body: %s (%d B) · new body %d B' % (dn, ob == tree, len(tree) // 2, len(nb) // 2))
        assert ob == tree, 'CONTROL FAILED for ' + dn
        newb[dn] = nb
    out = []
    for k, nm in enumerate(names):
        out.append('K %d %s %s' % (k, nm, newb[nm] if nm in newb else open(os.path.join(VS, 'records', R.esc(ns), R.esc(nm), 'k1.body'), 'rb').read().hex()))
    open(K + '/bodies', 'w').write('\n'.join(out) + '\n')

def diff(VS, K, ns):
    R = records(VS); a = os.path.join(VS, 'records', R.esc(ns)); b = os.path.join(K, 'root', R.esc(ns)); ch = []
    for d in sorted(set(os.listdir(a)) | set(os.listdir(b))):
        if not (os.path.isdir(os.path.join(a, d)) and os.path.isdir(os.path.join(b, d))):
            print('ONLY-ONE-SIDE', d, '(tree)' if os.path.isdir(os.path.join(a, d)) else '(new)'); ch.append(d); continue
        for f in sorted(set(os.listdir(os.path.join(a, d))) | set(os.listdir(os.path.join(b, d)))):
            pa, pb = os.path.join(a, d, f), os.path.join(b, d, f)
            if not (os.path.exists(pa) and os.path.exists(pb)): print('ONLY-ONE-SIDE', d, f); ch.append(d); continue
            if f == 'record':
                la = [l for l in open(pa, encoding='utf-8') if not l.startswith('minter')]
                lb = [l for l in open(pb, encoding='utf-8') if not l.startswith('minter')]
                if la != lb: print('DIFF', d, f); ch.append(d)
            elif not filecmp.cmp(pa, pb, shallow=False): print('DIFF', d, f); ch.append(d)
    open(K + '/changed', 'w').write('\n'.join(sorted(set(ch))) + '\n')

def install(VS, K, ns):
    R = records(VS); a = os.path.join(VS, 'records', R.esc(ns)); b = os.path.join(K, 'root', R.esc(ns))
    n = 0
    for d in open(K + '/changed').read().split('\n'):
        if not d: continue
        if os.path.isdir(os.path.join(a, d)): shutil.rmtree(os.path.join(a, d))
        if not os.path.isdir(os.path.join(b, d)): print('removed', d); continue   # a defn the edit removed
        shutil.copytree(os.path.join(b, d), os.path.join(a, d)); n += 1
    print('installed', n, 'record directories')

{'texts': texts, 'bodies': bodies, 'diff': diff, 'install': install}[sys.argv[1]](*sys.argv[2:])
