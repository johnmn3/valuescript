exec(open('u6graph.py').read())
import subprocess
seeds="""vs-map vs-filter vs-take vs-drop vs-concat vs-interleave vs-map-lazy vs-filter-lazy vs-doall vs-lazy-seq make-async-iterator map-transducer filter-transducer take-transducer drop-transducer vs-isReduced print-lazy print-seq-items vs-peek vs-pop""".split()
# the *-async steps: every defn whose name ends -async or -async-step or starts with async- / prog-h-*-async-wasm in the 4427-4910 block
line={}
for f in forms:
    if f['name']:line[f['name']]=src.count('\n',0,f['s'])+1
asyncs=[n for n,l in line.items() if 4420<=l<=4920 and (re.search(r'async',n))]
print('async family:',len(asyncs),asyncs)
defs={f['name']:f for f in forms if f['name']}
def refs(n,excl_self=True):
    r=[]
    for f in forms:
        if f['kind']=='declare':continue
        if f['name']==n:continue
        if n in f['syms']:r.append(f['name'] or '?')
    return r
for n in seeds:
    print(n,line.get(n),'<-',refs(n))
print('=====')
import glob
KEEP=set('node-seq vs-seq vs-cons vs-first vs-next'.split())
ranges=[(1740,3300),(3458,3620),(4420,4920)]
cand={n for n,l in line.items() if (any(a<=l<=b for a,b in ranges) or n in seeds) and n not in KEEP}
print('candidates',len(cand))
files=[p for p in glob.glob('../../src/vs/**/*.vs',recursive=True)+glob.glob('../../test/**/*.vs',recursive=True) if not p.endswith('src/vs/core.vs')]
extsyms={}
for p in files:
    for t in {x.rsplit('/',1)[-1] if len(x)>1 else x for x in SYM.findall(strip(open(p,encoding='utf-8',errors='replace').read()))}:
        if t in cand: extsyms.setdefault(t,[]).append(p)
print('external refs:',{k:v[:3] for k,v in extsyms.items()})
referers={n:set() for n in cand}
for f in forms:
    if f['kind']=='declare':continue
    for t in {x.rsplit('/',1)[-1] if len(x)>1 else x for x in f['syms']}:
        if t in cand and t!=f['name']: referers[t].add(f['name'])
extsyms.update({'vs-conj':['bake.vs:627'],'vs-pop':['bake.vs:627']})
dead=set(cand)-set(extsyms)
ch=True
while ch:
    ch=False
    for n in sorted(dead):
        if any(r not in dead for r in referers[n]):
            dead.discard(n);ch=True
print('dead',len(dead))
print('live candidates (stay):',sorted(cand-dead))
print('seeds status:',{s:(s in dead) for s in seeds})
print('dead beyond seeds+async:',sorted(dead-set(seeds)-set(asyncs)))
json.dump(sorted(dead),open('u6dead.json','w'))
