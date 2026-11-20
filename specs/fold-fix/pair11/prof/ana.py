# ana.py profile.json names [topN] [focus-substring]: self / inclusive sample shares by function (names sidecar)
import json,sys,re,collections
import os; OFF=int(os.environ.get("OFF","21"))
p=json.load(open(sys.argv[1])); nm={}
for l in open(sys.argv[2]):
    a=l.rstrip('\n').split('\t')
    if len(a)==2 and a[0].isdigit(): nm[int(a[0])]=a[1]
N=int(sys.argv[3]) if len(sys.argv)>3 else 30; foc=sys.argv[4] if len(sys.argv)>4 else None
t=p['threads'][0]; S=t['stringArray']; ft=t['frameTable']; fu=t['funcTable']; st=t['stackTable']
def fname(fr):
    s=S[fu['name'][ft['func'][fr]]]; m=re.match(r'<wasm function (\d+)>',s)
    return nm.get(int(m.group(1))+OFF,"fn"+m.group(1)) if m else s
fpre=st['prefix']; ffr=st['frame']
def chain(s):
    out=[]
    while s is not None: out.append(fname(ffr[s])); s=fpre[s]
    return out
self_=collections.Counter(); inc=collections.Counter(); tot=0; under=collections.Counter()
for s in t['samples']['stack']:
    if s is None: continue
    c=chain(s); tot+=1
    if foc and not any(foc in x for x in c): continue
    self_[c[0]]+=1
    for x in set(c): inc[x]+=1
    if foc:
        i=max(k for k,x in enumerate(c) if foc in x)
        if i>0: under[c[i-1]]+=1
print('samples',tot,'focus',foc,sum(self_.values()))
print('--- self'); [print(f'{v*100/tot:5.1f}% {k}') for k,v in self_.most_common(N)]
print('--- inclusive'); [print(f'{v*100/tot:5.1f}% {k}') for k,v in inc.most_common(N)]
if foc: print('--- direct callees of focus'); [print(f'{v*100/tot:5.1f}% {k}') for k,v in under.most_common(N)]
