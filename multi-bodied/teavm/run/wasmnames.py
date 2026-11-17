import sys
# print function names (by index) and type names from a wasm module's name section
b=open(sys.argv[1],'rb').read()
def leb(i):
    r=s=0
    while True:
        x=b[i]; i+=1; r|=(x&0x7f)<<s; s+=7
        if x<0x80: return r,i
i=8; want=[int(x) for x in sys.argv[2:]]
while i<len(b):
    sid=b[i]; i+=1; size,i=leb(i); end=i+size
    if sid==0:
        nl,j=leb(i); name=b[j:j+nl].decode(); j+=nl
        if name=='name':
            while j<end:
                sub=b[j]; j+=1; sl,j=leb(j); se=j+sl
                if sub in (1,4):
                    n,k=leb(j)
                    for _ in range(n):
                        idx,k=leb(k); l,k=leb(k); nm=b[k:k+l].decode('utf8','replace'); k+=l
                        if idx in want: print(('func' if sub==1 else 'type'),idx,nm)
                j=se
    i=end
