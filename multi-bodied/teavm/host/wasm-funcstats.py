# Code-section function-size census of a wasm module: python3 wasm-funcstats.py IMAGE.wasm
# (J-pins: tells whether compile RSS is count-driven or a few giant functions.)
import sys
d=open(sys.argv[1],'rb').read()
def leb(p):
    r=0;s=0
    while True:
        b=d[p];p+=1;r|=(b&0x7f)<<s;s+=7
        if b<0x80:return r,p
p=8
while p<len(d):
    sid=d[p];p+=1;sz,p=leb(p)
    if sid==10:
        n,q=leb(p);sizes=[]
        for i in range(n):
            fsz,q=leb(q);sizes.append(fsz);q+=fsz
        sizes.sort(reverse=True)
        print("funcs",n,"total",sum(sizes),"top",sizes[:15],"median",sizes[n//2])
        import bisect
        for t in (1000,10000,50000,100000): print(">",t,sum(1 for s in sizes if s>t))
    else: print("sec",sid,sz)
    p+=sz
