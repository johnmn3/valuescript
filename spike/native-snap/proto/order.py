import subprocess, glob, bisect, collections
so='/tmp/nsm/so/f0.so'
segs=[]
for l in subprocess.run(['readelf','-lW',so],capture_output=True,text=True).stdout.splitlines():
    p=l.split()
    if p and p[0]=='LOAD': segs.append((int(p[1],16),int(p[2],16),int(p[4],16)))
def off2va(o):
    for so_,va,fs in segs:
        if so_<=o<so_+fs: return va+(o-so_)
syms=[]
for l in subprocess.run(['nm','-n','-S','--defined-only',so],capture_output=True,text=True).stdout.splitlines():
    p=l.split()
    if len(p)==4: syms.append((int(p[0],16),int(p[1],16),p[3]))
addrs=[a for a,_,_ in syms]
cnt=collections.Counter()
for f in glob.glob('/tmp/nsm/pm-*.txt'):
    seen=set()
    for l in open(f):
        perm,o=l.split()
        if perm=='rw-p': continue
        va=off2va(int(o,16))
        if va is None: continue
        i=max(bisect.bisect_right(addrs,va)-1,0)
        while i<len(syms) and syms[i][0]<va+4096:
            a,sz,n=syms[i]
            if a+sz>va: seen.add(n)
            i+=1
    cnt.update(seen)
order=[n for n,_ in sorted(cnt.items(),key=lambda x:-x[1])]
open('/tmp/nsm/order.txt','w').write('\n'.join(order)+'\n')
tot=sum(sz for a,sz,n in syms if n in cnt)
print(len(order),'symbols, bytes',tot)
