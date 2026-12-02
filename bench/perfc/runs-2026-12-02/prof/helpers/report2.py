# bench seat analysis helper (not pipeline): ONE pass over a perf.data of prof_rows.clj -> the program process's
# folded stacks (named) + an inclusive and a self table.
#   report2.py <perf.data> <prof.all.tsv> <aot key dir fragment> <PROF line> <out prefix>
import re,subprocess,sys,collections
data,names_p,keyfrag,profline,outp=sys.argv[1:6]
nm={}
for l in open(names_p):
    t=l.rstrip('\n').split('\t'); nm[int(t[0])]=(t[1],t[2])
def dem(s): return re.sub(r'_([0-9a-f]{2})', lambda m: chr(int(m.group(1),16)), s)
def name(sym,dso):
    if keyfrag in dso:
        m=re.match(r'^U_(\d+)$',sym)
        if m:
            i=int(m.group(1))
            return (nm[i][0]+((' ['+nm[i][1]+']') if nm[i][1] else '')) if i in nm else sym
        if sym.startswith('F_'): return dem(sym[2:])
        return sym
    base=dso.rsplit('/',1)[-1] if dso else '?'
    if 'prebuilt' in dso: base='other-module.so'
    return f"{sym}@{base}"
p=subprocess.Popen(['perf','script','-i',data,'--comm','vs-load','-F','pid,ip,sym,dso'],stdout=subprocess.PIPE,text=True,errors='replace')
bypid=collections.defaultdict(list); cur=None; pid=None
for l in p.stdout:
    if not l.strip():
        if cur is not None and pid is not None: bypid[pid].append(cur)
        cur=None; pid=None; continue
    if not l.startswith('\t'):
        try: pid=int(l.strip().split()[0]); cur=[]
        except: pid=None; cur=None
        continue
    if cur is None: continue
    m=re.match(r'^\s+[0-9a-f]+\s+(.*?)\s+\(([^)]*)\)\s*$', l)
    if m:
        sym,dso=m.group(1),m.group(2)
        if dso=='inlined': continue
        cur.append(name(sym.split('+')[0],dso))
if cur is not None and pid is not None: bypid[pid].append(cur)
if not bypid: sys.exit("no samples")
main=max(bypid,key=lambda k: len(bypid[k]))
stacks=[list(reversed(s)) for s in bypid[main]]   # root -> leaf
MAIN='perfc.prof-rows/-main'
inmain=[]
for s in stacks:
    if MAIN in s:
        i=len(s)-1-s[::-1].index(MAIN)
        inmain.append(s[i:])
N=len(inmain)
if N==0: sys.exit("no samples under -main")
fold=collections.Counter(';'.join(s) for s in inmain)
with open(outp+'.folded','w') as f:
    for k,v in fold.most_common(): f.write(f"{k} {v}\n")
inc=collections.Counter(); selfc=collections.Counter()
for s in inmain:
    for fn in set(s): inc[fn]+=1
    selfc[s[-1]]+=1
boiler={fn for fn,c in inc.items() if c>=0.995*N}
with open(outp+'.txt','w') as f:
    f.write(profline.strip()+f" | samples {N} (process {main}; {len(stacks)-N} outside -main dropped)\n")
    f.write("frames on every stack (omitted below): "+', '.join(sorted(boiler))+"\n")
    f.write("INCL%  SELF%  function [source]\n")
    for fn,c in inc.most_common():
        if fn in boiler: continue
        if 100.0*c/N<0.7: break
        f.write(f"{100.0*c/N:6.2f} {100.0*selfc.get(fn,0)/N:6.2f}  {fn}\n")
    f.write("SELF% top\n")
    for fn,c in selfc.most_common(40): f.write(f"{100.0*c/N:6.2f}  {fn}\n")
print(N)
