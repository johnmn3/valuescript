#!/usr/bin/env python3
# q.py — query one op's sampled stacks (bench seat, perf research; analysis helper, not pipeline).
#   q.py <op> any   '<regex>'    share of samples with ANY frame matching (inclusive; "if this were free")
#   q.py <op> under '<regex>'    of the samples under a matching frame: its immediate callees and the leaf (self) functions
#   q.py <op> callers '<regex>'  immediate callers of matching frames
#   q.py <op> none  '<regex>'    share of samples with NO frame matching (what is left if all of it were free)
#   q.py <op> top [n]            the inclusive / self table again (first n lines, default 40)
#   q.py list                    the ops and their ns/op
# Shares are % of the op's samples (the program process, stacks under -main). A regex is matched against the frame's
# NAME, which carries its source as  name [file.vs:line]  for kernel/runtime internals.
import re,sys,os,collections,glob
R=os.path.join(os.path.dirname(os.path.abspath(__file__)),'reports')
def load(op):
    S=[]
    for l in open(os.path.join(R,op+'.folded')):
        st,c=l.rstrip('\n').rsplit(' ',1); S.append((st.split(';'),int(c)))
    return S
if len(sys.argv)<2 or sys.argv[1]=='list':
    for f in sorted(glob.glob(os.path.join(R,'*.txt'))): print(os.path.basename(f)[:-4].ljust(18), open(f).readline().strip()[:110])
    sys.exit(0)
op,cmd=sys.argv[1],sys.argv[2]
if cmd=='top':
    n=int(sys.argv[3]) if len(sys.argv)>3 else 40
    print(''.join(open(os.path.join(R,op+'.txt')).readlines()[:n+3])); sys.exit(0)
rx=re.compile(sys.argv[3]); S=load(op); N=sum(c for _,c in S)
if cmd in('any','none'):
    h=sum(c for fr,c in S if any(rx.search(x) for x in fr))
    print(f"{op}: {100.0*(h if cmd=='any' else N-h)/N:.1f}% of {N} samples have {'a' if cmd=='any' else 'NO'} frame matching /{sys.argv[3]}/")
elif cmd=='under':
    kid=collections.Counter(); leaf=collections.Counter(); h=0
    for fr,c in S:
        idx=[i for i,x in enumerate(fr) if rx.search(x)]
        if not idx: continue
        h+=c; i=idx[0]
        kid[fr[i+1] if i+1<len(fr) else '(self)']+=c; leaf[fr[-1]]+=c
    print(f"{op}: {100.0*h/N:.1f}% under /{sys.argv[3]}/ (outermost match). Immediate callees, % of all samples:")
    for k,c in kid.most_common(14): print(f"  {100.0*c/N:6.2f}  {k}")
    print("leaf (self) functions under it:")
    for k,c in leaf.most_common(18): print(f"  {100.0*c/N:6.2f}  {k}")
elif cmd=='callers':
    cal=collections.Counter(); h=0
    for fr,c in S:
        for i,x in enumerate(fr):
            if rx.search(x): cal[fr[i-1] if i>0 else '(root)']+=c; h+=c; break
    print(f"{op}: callers of the outermost frame matching /{sys.argv[3]}/ ({100.0*h/N:.1f}%):")
    for k,c in cal.most_common(14): print(f"  {100.0*c/N:6.2f}  {k}")
