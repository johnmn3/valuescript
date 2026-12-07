#!/usr/bin/env python3
# for each conflicted record: take "theirs" body, minter line = same minter with cutoff list = union (ours order then theirs)
import subprocess,sys
files=subprocess.run(['git','diff','--name-only','--diff-filter=U'],capture_output=True,text=True).stdout.split()
bad=[]
for f in files:
    if not f.endswith('/record'): bad.append(f); continue
    def get(st):
        return subprocess.run(['git','show',f':{st}:{f}'],capture_output=True,text=True).stdout
    o,t=get(2),get(3)
    def split(s):
        L=s.splitlines(); m=[l for l in L if l.startswith('minter ')]
        return L,m[0] if m else None
    ol,om=split(o); tl,tm=split(t)
    strip=lambda L:[l for l in L if not l.startswith('minter ')]
    if strip(ol)!=strip(tl) or not om or not tm or om.split()[1]!=tm.split()[1]: bad.append(f); continue
    def cuts(m):
        for p in m.split()[2:]:
            if p.startswith('cutoff='): return p[7:].split(',')
        return []
    u=[]
    for c in cuts(om)+cuts(tm):
        if c and c not in u: u.append(c)
    rest=[p for p in tm.split()[2:] if not p.startswith('cutoff=')]
    nm=' '.join(['minter',tm.split()[1]]+(['cutoff='+','.join(u)] if u else [])+rest)
    open(f,'w').write('\n'.join(nm if l.startswith('minter ') else l for l in tl)+('\n' if t.endswith('\n') else ''))
    subprocess.run(['git','add',f])
print('unioned',len(files)-len(bad),'left',len(bad)); [print(' ',b) for b in bad]
