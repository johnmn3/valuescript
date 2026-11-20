# perfunder.py perf.txt names tid focus [N]: samples of thread tid under the frame `focus`: direct callees + leaf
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
tid=int(sys.argv[3]); foc=sys.argv[4]; N=int(sys.argv[5]) if len(sys.argv)>5 else 20
ch=collections.Counter(); inc=collections.Counter(); n=0; ts=[]
for t,tm,c in smp:
    if t!=tid: continue
    idx=[i for i,x in enumerate(c) if x==foc]
    if not idx: continue
    n+=1; i=max(idx); ts.append(tm)
    ch[c[i-1] if i>0 else '(self)']+=1
    for x in set(c[:i]): inc[x]+=1
print(f'{foc} on {tid}: {n} samples, span {1000*(max(ts)-min(ts)) if ts else 0:.1f} ms')
print('-- direct:', ', '.join(f'{k} {v}' for k,v in ch.most_common(N)))
print('-- incl:', ', '.join(f'{k} {v}' for k,v in inc.most_common(N)))
