import json,re,sys,collections
NM={}
for l in open(sys.argv[2]):
    a,_,n=l.rstrip('\n').partition('\t')
    if n: NM[int(a)]=n
d=json.load(open(sys.argv[1]));t=d['threads'][0];S=t['stringArray']
fn=t['funcTable']['name'];ff=t['frameTable']['func'];st=t['stackTable']
w=t['samples']['weight'] or [1]*t['samples']['length'];tot=sum(w)
def idx(f):
    m=re.search(r'wasm function (\d+)',S[fn[f]]);return int(m[1])+21 if m else -1
root=int(sys.argv[3]);depth=int(sys.argv[4]);c=collections.Counter()
for s,wt in zip(t['samples']['stack'],w):
    if s is None: continue
    ch=[];x=s
    while x is not None: ch.append(idx(ff[st['frame'][x]]));x=st['prefix'][x]
    ch=ch[::-1]
    if root in ch:
        j=ch.index(root);p=ch[j:j+depth+1]
        c[' > '.join(f'{a}:{NM.get(a,"?")}' for a in p)]+=wt
for k,v in sorted(c.items(),key=lambda x:-x[1])[:25]: print(f'{100*v/tot:5.2f}% {k}')
