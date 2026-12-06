import sys
def uleb(b,o):
    r=sh=0
    while True:
        x=b[o]; o+=1; r|=(x&0x7f)<<sh; sh+=7
        if not x&0x80: return r,o
def parse(p):
    b=open(p,'rb').read(); o=0; out=[]
    while o<len(b):
        tag,o=uleb(b,o)
        if tag!=5: break
        i,o=uleb(b,o); t1,o=uleb(b,o); form,o=uleb(b,o); kind,o=uleb(b,o); nl,o=uleb(b,o); name=b[o:o+nl]; o+=nl
        nlv,o=uleb(b,o); lv=[]
        for _ in range(nlv):
            a,o=uleb(b,o); l,o=uleb(b,o); lv.append((a,b[o:o+l])); o+=l
        ml,o=uleb(b,o); o+=ml if False else 0
        out.append(dict(i=i,form=form,kind=kind,name=name,leaves=lv,modlen=ml))
    return out,o,len(b)
if __name__=='__main__':
    for p in sys.argv[1:]:
        recs,o,n=parse(p); print(p,o,n)
        for r in recs: print(' ',r['i'],r['form'],r['kind'],r['name'],r['modlen'],[(a,t[:30]) for a,t in r['leaves']])
