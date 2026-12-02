# bench seat analysis helper (not pipeline): the runtime calls each row function's emitted C makes, in order.
#   emitted.py <aot c dir> <prof.all.tsv> <out dir>
import re,sys,glob,os
cdir,names_p,outd=sys.argv[1:4]
os.makedirs(outd,exist_ok=True)
nm={}
for l in open(names_p):
    t=l.rstrip('\n').split('\t'); nm[int(t[0])]=t[1]
def dem(s): return re.sub(r'_([0-9a-f]{2})', lambda m: chr(int(m.group(1),16)), s)
def name(sym):
    m=re.match(r'^U_(\d+)$',sym)
    if m: return nm.get(int(m.group(1)),sym)
    return dem(sym[2:]) if sym.startswith('F_') else sym
for f in sorted(glob.glob(os.path.join(cdir,'module.n.perfc*.c'))):
    src=open(f).read().split('\n')
    i=0
    while i<len(src):
        m=re.match(r'^VS_HIDDEN \w+ (F_perfc_2eprof_2drows_2f\w+)\(vs_inst \*I[^;]*\) \{$', src[i])
        if not m: i+=1; continue
        fn=name(m.group(1)); j=i+1; body=[]
        while j<len(src) and src[j]!='}': body.append(src[j]); j+=1
        short=fn.split('/')[-1]
        if '~' in short: i=j; continue
        out=[f"{fn}: {len(body)} lines of emitted C; calls in order (label lines kept so loops are visible)"]
        for b in body:
            b=b.strip()
            c=re.findall(r'\b(F_\w+|U_\d+)\(', b)
            if c: out.append('  call '+', '.join(name(x) for x in c))
            elif re.match(r'^L\d+: ;$',b) or b.startswith('goto ') or b.startswith('if (') and 'goto' in b: out.append('  '+b)
        # collapse runs of pure control lines
        res=[]; ctl=0
        for o in out:
            if o.startswith('  call') or o.endswith('order (label lines kept so loops are visible)'):
                if ctl: res.append(f'  … {ctl} branch/label lines'); ctl=0
                res.append(o)
            else: ctl+=1
        open(os.path.join(outd,short+'.calls.txt'),'w').write('\n'.join(res)+'\n')
        i=j
print(len(os.listdir(outd)))
