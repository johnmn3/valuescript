# bench seat analysis helper (not pipeline): per-op inclusive share of each mechanism, from the folded stacks.
#   matrix.py <reports dir> <out.tsv> [--union "label=regex|regex" ...]
# A sample counts for a mechanism when ANY frame of its stack matches; shares overlap (a boxed add under a scope
# close counts for both), which is what "if this were free" needs. `rest` = samples matching no mechanism.
import re,sys,os,glob
rd,outp=sys.argv[1:3]
MECH=[
 ('scope-open',  r'^program/leg:r\.so$'),
 ('scope-close', r'^program/leg:r\.sc$'),
 ('keep-set',    r'^program/leg:r\.cy$'),
 ('hold-legs',   r'^program/leg:r\.(hs|ls)$'),
 ('TALLY-any',   r'\[tally\.vs:|^tally_|^tl_'),
 ('ALLOC-any',   r'\[alloc\.vs:'),
 ('box-number',  r'leg:runtime\.box-|^mk_lng|^mk_dbl|cbox_|box_i32|box_f64|rt-lng-bits'),
 ('generic-num', r'prog:vs\.core/num-|^n_arith|^numk|^isnumf'),
 ('SHA/seal',    r'\[sha256\.vs:|^sha_|seal'),
 ('ks-shim',     r'^ks_(load|store)'),
 ('guard',       r'^pm_enter|^pm_leave|pm_guard'),
 ('equality',    r'^eq_raw|values-equal|^ident_raw|prog:identical\?|veq'),
 ('HAMT',        r'\[hamt\.vs:'),
 ('VEC',         r'\[vec\.vs:'),
 ('LIST',        r'\[list\.vs:'),
 ('STRING',      r'\[string\.vs:'),
 ('epoch/pin',   r'epoch|tally_pin|retire_'),
 ('atom',        r'\[atom\.vs:|atom_cas|tally_atom'),
]
extra=[]
args=sys.argv[3:]
i=0
while i<len(args):
    if args[i]=='--union': lab,rx=args[i+1].split('=',1); extra.append((lab,rx)); i+=2
    else: i+=1
M=[(l,re.compile(r)) for l,r in MECH+extra]
rows=[]
for f in sorted(glob.glob(os.path.join(rd,'*.folded'))):
    op=os.path.basename(f)[:-7]
    tot=0; hit={l:0 for l,_ in M}; rest=0; selfloop=0
    for line in open(f):
        st,c=line.rstrip('\n').rsplit(' ',1); c=int(c); fr=st.split(';'); tot+=c
        anyhit=False
        for l,rx in M:
            if any(rx.search(x) for x in fr): hit[l]+=c; anyhit=anyhit or (l not in [e[0] for e in extra])
        if not anyhit: rest+=c
        leaf=fr[-1]
        if re.match(r'^clo-[0-9a-f]{16}$',leaf) or leaf.startswith('perfc.prof-rows/'): selfloop+=c
    hdr=open(os.path.join(rd,op+'.txt')).readline()
    m=re.search(r'ns/op ([\d.eE+-]+)',hdr); ns=float(m.group(1)) if m else float('nan')
    rows.append((op,ns,tot,{l:100.0*hit[l]/tot for l,_ in M},100.0*selfloop/tot,100.0*rest/tot))
with open(outp,'w') as f:
    f.write('op\tns/op\tsamples\t'+'\t'.join(l for l,_ in M)+'\tloop-self\trest\n')
    for op,ns,tot,h,sl,rest in rows:
        f.write(f"{op}\t{ns:.3f}\t{tot}\t"+'\t'.join(f"{h[l]:.1f}" for l,_ in M)+f"\t{sl:.1f}\t{rest:.1f}\n")
print(len(rows),"ops")
