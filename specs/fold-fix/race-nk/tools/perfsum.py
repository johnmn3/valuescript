# perfsum.py perf.txt names [focus-thread-min-samples]: per-thread time span, leaf and inclusive wasm-function shares
import re,sys,collections
nm={}
for l in open(sys.argv[2]):
    a=l.rstrip('\n').split('\t')
    if len(a)==2 and a[0].isdigit(): nm[int(a[0])]=a[1]
smp=[]; cur=None
for line in open(sys.argv[1]):
    if not line.startswith('\t') and line.strip():
        m=re.match(r'\s*(\d+)\s+([\d.]+):',line); cur=[int(m.group(1)),float(m.group(2)),[]]; smp.append(cur)
    elif line.strip():
        s=line.strip().split(' ',1)[1] if ' ' in line.strip() else ''
        m=re.search(r'function\[(\d+)\]',s)
        cur[2].append(nm.get(int(m.group(1)), 'w'+m.group(1)) if m else s.split(' (')[0])
tids=collections.Counter(s[0] for s in smp); t0=min(s[1] for s in smp); N=int(sys.argv[3]) if len(sys.argv)>3 else 12
for tid,_ in tids.most_common():
    ss=[s for s in smp if s[0]==tid]
    if len(ss)<5: continue
    print(f'tid {tid}: {len(ss)} samples, {1000*(ss[0][1]-t0):.0f}..{1000*(ss[-1][1]-t0):.0f} ms')
    top=collections.Counter(); inc=collections.Counter()
    for s in ss:
        top[s[2][0] if s[2] else '?']+=1
        for x in set(s[2]):
            if '/' in x or x.startswith('form'): inc[x]+=1
    print('   leaf:', ', '.join(f'{k} {v}' for k,v in top.most_common(N)))
    print('   incl:', ', '.join(f'{k} {v}' for k,v in inc.most_common(N)))
