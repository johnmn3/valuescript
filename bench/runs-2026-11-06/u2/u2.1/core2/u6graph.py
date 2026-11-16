import re,sys,json
src=open('../../src/vs/core.vs',encoding='utf-8').read()
def scan(src):
    """top-level forms: (start,end) char spans; depth-0 only, skipping ; comments, strings, \\x chars"""
    out=[];k=0;n=len(src);d=0;st=None
    while k<n:
        c=src[k]
        if c==';':
            while k<n and src[k]!='\n':k+=1
            continue
        if c=='"':
            k+=1
            while k<n and src[k]!='"':k+=2 if src[k]=='\\' else 1
            k+=1;continue
        if c=='\\':k+=2;continue
        if c in '([{':
            if d==0:st=k
            d+=1
        elif c in ')]}':
            d-=1
            if d==0:out.append((st,k+1))
        k+=1
    return out
def strip(t):
    """text without comments and strings (strings replaced by quote-free blanks but keep nothing)"""
    o=[];k=0;n=len(t)
    while k<n:
        c=t[k]
        if c==';':
            while k<n and t[k]!='\n':k+=1
            continue
        if c=='"':
            k+=1
            while k<n and t[k]!='"':k+=2 if t[k]=='\\' else 1
            k+=1;o.append(' ');continue
        if c=='\\':k+=2;o.append(' ');continue
        o.append(c);k+=1
    return ''.join(o)
SYM=re.compile(r"[^\s()\[\]{}\"';`~@^,]+")
forms=[]
for s,e in scan(src):
    t=src[s:e]
    m=re.match(r"\((defn-?|def|defmacro|declare|defonce)\s+(\S+)",t)
    forms.append(dict(s=s,e=e,kind=m.group(1) if m else None,name=m.group(2) if m and m.group(1)!='declare' else None,text=t,syms=set(SYM.findall(strip(t)))))
json.dump([[f['kind'],f['name'],src.count('\n',0,f['s'])+1] for f in forms],open('forms.json','w'))
