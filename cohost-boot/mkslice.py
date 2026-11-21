import sys,os
src=open(sys.argv[1]).read(); OUT=sys.argv[2]; sys.argv=sys.argv[2:]
def forms(t):
    out=[];i=0;n=len(t);depth=0;start=None
    while i<n:
        c=t[i]
        if c==';':
            while i<n and t[i]!='\n': i+=1
            continue
        if c=='\\':
            i+=2
            while i<n and t[i].isalnum(): i+=1
            continue
        if c=='"':
            i+=1
            while t[i]!='"':
                if t[i]=='\\': i+=1
                i+=1
            i+=1; continue
        if c in '([{':
            if depth==0 and start is None: start=i
            depth+=1
        elif c in ')]}':
            depth-=1
            if depth==0:
                out.append(t[start:i+1]); start=None
        elif depth==0 and start is None and not c.isspace():
            # prefix chars (#, ^, ', `) or a bare atom: begin a form at this char
            start=i
            if c not in "#^'`@~":
                j=i
                while j<n and not t[j].isspace() and t[j] not in '()[]{}': j+=1
                out.append(t[i:j]); start=None; i=j; continue
        i+=1
    return out
fs=forms(src); print('forms',len(fs))
for n in map(int,sys.argv[1:]):
    d=OUT+('/all' if n>=9999 else '/%d'%n)+'/clojure'; os.makedirs(d,exist_ok=True)
    open(d+'/core.clj','w').write('\n\n'.join(fs[:n])+'\n')
    print(n, fs[min(n,len(fs))-1][:60].replace('\n',' '))
