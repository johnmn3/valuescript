# under.py profile.json names OFF focus [N]: inclusive + self shares of everything under the deepest `focus` frame
import json,re,sys,collections
p=json.load(open(sys.argv[1])); nm={}
for l in open(sys.argv[2]):
    a=l.rstrip('\n').split('\t')
    if len(a)==2 and a[0].isdigit(): nm[int(a[0])]=a[1]
OFF=int(sys.argv[3]); foc=sys.argv[4]; N=int(sys.argv[5]) if len(sys.argv)>5 else 30
t=p['threads'][0]; S=t['stringArray']; ft=t['frameTable']; fu=t['funcTable']; st=t['stackTable']
def fname(fr):
    s=S[fu['name'][ft['func'][fr]]]; m=re.match(r'<wasm function (\d+)>',s)
    return nm.get(int(m.group(1))+OFF,"fn"+m.group(1)) if m else s
inc=collections.Counter(); slf=collections.Counter(); n=0; tot=0
for s in t['samples']['stack']:
    if s is None: continue
    tot+=1; c=[]
    while s is not None: c.append(fname(st['frame'][s])); s=st['prefix'][s]
    idx=[i for i,x in enumerate(c) if foc in x]
    if not idx: continue
    n+=1; sub=c[:min(idx)+1]
    slf[sub[0]]+=1
    for x in set(sub): inc[x]+=1
print(f'total {tot} focus {foc} {n}')
print('-- inclusive'); [print(f'{v:6d} {k}') for k,v in inc.most_common(N)]
print('-- self'); [print(f'{v:6d} {k}') for k,v in slf.most_common(N)]
