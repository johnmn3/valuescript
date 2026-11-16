import json,re,sys,collections
NM={}
for l in open('all.names'):
    a,_,n=l.rstrip('\n').partition('\t')
    if n: NM[int(a)]=n
NM.update({2871:'?eek-caller(prog_runtime)',2880:'?kcas-inner',3002:'?',3003:'?',3004:'?',3217:'?',3330:'?'})
cats=[('sha256 (block seal / canonical hash)',r'sha|_seal|seal_|_ser_|_val_canon|_leaf_hash|read_be32|write_be32'),
('keystream (eek pool, ks_*)',r'eek_|ks_|eek-caller'),
('tally (tl_*, tally_*)',r'kernel:(tl_|tally_)'),
('allocator / pages / bitmap / free',r'alloc|free|page|bitmap|fl_pop|region|read_(data|class|bm|total)|block_off|max_blocks|_eve_region|domain'),
('debug trace (w7dbg)',r'w7dbg'),
('collections (vec/hamt/slot)',r'vec|hamt|slot|node|eve_|write_block_type'),
('program + vs.core',r'vs\.core|program|vanilla|ROW|clo-|closures|form|lazy|_start'),
]
d=json.load(open(sys.argv[1]));t=d['threads'][0];S=t['stringArray']
fn=t['funcTable']['name'];ff=t['frameTable']['func'];st=t['stackTable']
w=t['samples']['weight'] or [1]*t['samples']['length'];tot=sum(w)
c=collections.Counter();unk=collections.Counter()
for s,wt in zip(t['samples']['stack'],w):
    if s is None: continue
    m=re.search(r'wasm function (\d+)',S[fn[ff[st['frame'][s]]]]);i=int(m[1])+21 if m else -1
    n=NM.get(i,'?')
    for k,p in cats:
        if re.search(p,n): c[k]+=wt;break
    else: c['other']+=wt;unk[f'{i}:{n}']+=wt
for k,v in c.most_common(): print(f'{100*v/tot:6.2f}%  {k}')
print('other top:',[(k,round(100*v/tot,2)) for k,v in unk.most_common(12)])
