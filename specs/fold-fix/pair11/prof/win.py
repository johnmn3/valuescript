import json,re,collections,sys,itertools,os
prof,nmf,WA,WB=sys.argv[1],sys.argv[2],float(sys.argv[3]),float(sys.argv[4]); FOC=sys.argv[5] if len(sys.argv)>5 else None
sys.argv=['',prof,nmf]
exec(open('/workspace/jobs/vol/1brc/w11/prof/ana.py').read().split("self_=collections.Counter()")[0])
sm=t['samples']; ts=list(itertools.accumulate(sm['timeDeltas'])); end=ts[-1]
n=0; callee=collections.Counter(); selfc=collections.Counter()
for s,tm in zip(sm['stack'],ts):
    if s is None or not(float(WA)<=end-tm<float(WB)): continue
    c=chain(s); n+=1
    if FOC in c:
        i=c.index(FOC)   # innermost occurrence
        callee[c[i-1] if i>0 else '(self)']+=1
        selfc[c[0]]+=1
print('window samples',n,"focus",FOC)
print('callees:',', '.join(f'{k} {v*100//n}%' for k,v in callee.most_common(14)))
print('self under focus:',', '.join(f'{k} {v*100//n}%' for k,v in selfc.most_common(14)))
