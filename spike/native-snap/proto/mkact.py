# prototype: passive-baked snap.wasm -> snap-img.wasm (no dump segments, no memory.init) + the image is dump.bin
import sys
src, dumpf, out = sys.argv[1:4]
d = bytearray(open(src,'rb').read()); dump = open(dumpf,'rb').read()
def uleb(b,i):
    r=s=0
    while True:
        x=b[i];i+=1;r|=(x&0x7f)<<s;s+=7
        if x<0x80: return r,i
def enc_u(n):
    o=bytearray()
    while True:
        x=n&0x7f;n>>=7
        if n: o.append(x|0x80)
        else: o.append(x); return bytes(o)
def enc_s(n):
    o=bytearray()
    while True:
        x=n&0x7f;n>>=7
        if (n==0 and not x&0x40) or (n==-1 and x&0x40): o.append(x); return bytes(o)
        o.append(x|0x80)
secs=[]; i=8
while i<len(d):
    sid=d[i]; sz,j=uleb(d,i+1); secs.append([sid,i,j,j+sz]); i=j+sz
sec={s[0]:s for s in secs}
# data section
_,_,ds,de=sec[11]; nseg,p=uleb(d,ds)
segstart=[]
for k in range(nseg):
    segstart.append(p); fl,p=uleb(d,p)
    if fl==2: _,p=uleb(d,p)
    if fl in(0,2):
        while d[p]!=0x0b: p+=1
        p+=1
    ln,p=uleb(d,p); p+=ln
nmut=int(sys.argv[4]); gb=8*nmut; n=len(dump)-gb
z=bytes(4096); runs=[]; cur=None
for q in range(0,n,4096):
    nz = dump[q:q+4096]!=z
    if nz and cur: cur[1]+=4096
    elif nz: cur=[q,4096]
    elif cur: runs.append(cur); cur=None
if cur: runs.append(cur)
runs.append([n,gb])
nseg0=nseg-len(runs); print('nseg',nseg,'nseg0',nseg0,'runs',len(runs))
init=b''.join(b'\x41'+enc_s(o)+b'\x41\x00\x41'+enc_s(l)+b'\xfc'+enc_u(8)+enc_u(nseg0+j)+b'\x00\xfc'+enc_u(9)+enc_u(nseg0+j) for j,(o,l) in enumerate(runs))
_,_,cs,ce=sec[10]
pos=d.find(init,cs,ce); assert pos>0 and d.find(init,pos+1,ce)<0, pos
d[pos:pos+len(init)]=b'\x01'*len(init)
tail=bytearray()
for j,(o,l) in enumerate(runs):
    p=segstart[nseg0+j]; fl,p2=uleb(d,p); assert fl==1; ln,p3=uleb(d,p2); assert ln==l
    tail+=b'\x00\x41'+enc_s(o)+b'\x0b'+enc_u(l)+bytes(d[p3:p3+l])
newdata=enc_u(nseg)+bytes(d[segstart[0]:segstart[nseg0]])+bytes(tail)
dc=enc_u(nseg)
outb=bytearray(d[:8])
for sid,hs,bs,be in secs:
    if sid==11: outb+=bytes([11])+enc_u(len(newdata))+newdata
    elif sid==12: outb+=bytes([12])+enc_u(len(dc))+dc
    else: outb+=d[hs:be]
open(out,'wb').write(outb); print('wrote',len(outb))
