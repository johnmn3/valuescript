import json,re,sys,collections
NM={}
for l in open('all.names'):
    a,_,n=l.rstrip('\n').partition('\t')
    if n: NM[int(a)]=n
d=json.load(open(sys.argv[1]));t=d['threads'][0];S=t['stringArray']
fn=t['funcTable']['name'];ff=t['frameTable']['func'];st=t['stackTable']
def idx(f):
    m=re.search(r'wasm function (\d+)',S[fn[f]]);return int(m[1])+21 if m else -1
def N(i): return f'{i}:{NM.get(i,"?")}'
w=t['samples']['weight'] or [1]*t['samples']['length'];tot=sum(w)
inc=collections.Counter();selfc=collections.Counter();par=collections.defaultdict(collections.Counter)
cache={}
def chain(s):
    if s in cache:return cache[s]
    r=[];x=s
    while x is not None:r.append(idx(ff[st['frame'][x]]));x=st['prefix'][x]
    cache[s]=r;return r
for s,wt in zip(t['samples']['stack'],w):
    if s is None:continue
    c=chain(s);selfc[c[0]]+=wt
    for f in set(c):inc[f]+=wt
    for a,b in zip(c[1:],c[:-1]):par[b][a]+=wt
pc=lambda v:f'{100*v/tot:5.2f}%'
print('SELF top 40 (with top caller)')
for f,v in selfc.most_common(40):
    cl=par[f].most_common(2)
    print(pc(v),N(f),' <- ',', '.join(f'{N(a)} {pc(x)}' for a,x in cl))
print('\nINCLUSIVE top 70')
for f,v in inc.most_common(70):print(pc(v),'self',pc(selfc[f]),N(f))
