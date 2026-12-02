# bench seat analysis helper (not pipeline): map a linked program module's kernel-region function indices to kernel.wasm
# names by aligning code sizes (the link tree-shakes and relocates, so indices drift and a few sizes change).
import difflib, subprocess, re, sys
def sizes(path):
    out=subprocess.run(['wasm-objdump','-x',path],capture_output=True,text=True).stdout
    code=out[out.index('\nCode['):] if '\nCode[' in out else out
    res=[]
    for m in re.finditer(r'^ - func\[(\d+)\] size=(\d+)(?: <(.*)>)?$', code, re.M):
        res.append((int(m.group(1)), int(m.group(2)), m.group(3) or ''))
    return res
prog=sizes(sys.argv[1]); kern=sizes(sys.argv[2])
limit=int(sys.argv[3]) if len(sys.argv)>3 else 1600
P=[p for p in prog if p[0]<limit]
a=[p[1] for p in P]; b=[k[1] for k in kern]
sm=difflib.SequenceMatcher(None,a,b,autojunk=False)
mp={}
blocks=sm.get_matching_blocks()
pa=pb=0
for m in blocks:
    # gap before this block: equal-length gaps map 1:1 (sizes changed by relocation)
    ga=m.a-pa; gb=m.b-pb
    if ga==gb and ga>0:
        for i in range(ga): mp[P[pa+i][0]]=(kern[pb+i][0],kern[pb+i][2],'~')
    for i in range(m.size): mp[P[m.a+i][0]]=(kern[m.b+i][0],kern[m.b+i][2],'=')
    pa=m.a+m.size; pb=m.b+m.size
# nearest named neighbours for unnamed functions
kn={k[0]:k[2] for k in kern}
def near(ki):
    lo=ki
    while lo>=0 and not kn.get(lo): lo-=1
    hi=ki
    while hi<len(kern) and not kn.get(hi): hi+=1
    return (kn.get(lo,'?'), kn.get(hi,'?'))
with open(sys.argv[4],'w') as f:
    for pi in sorted(mp):
        ki,name,how=mp[pi]
        lo,hi=near(ki)
        f.write(f"{pi}\t{ki}\t{how}\t{name or ''}\t{lo}\t{hi}\n")
print("mapped",len(mp),"of",len(P),"exact",sum(1 for v in mp.values() if v[2]=='='))
