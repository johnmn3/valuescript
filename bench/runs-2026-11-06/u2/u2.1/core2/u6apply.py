exec(open('u6graph.py').read())
import json
dead=set(json.load(open('u6dead.json')))|{'vs-doall','vs-peek'}
dead-= {'vs-conj','vs-pop'}
L=src.split('\n')
# char offsets of line starts
starts=[0]
for l in L[:-1]:starts.append(starts[-1]+len(l)+1)
import bisect
def line_of(pos):return bisect.bisect_right(starts,pos)-1
del_lines=set()
names_done=[]
for f in forms:
    if f['name'] in dead and f['kind'] in ('defn','defn-','def'):
        a=line_of(f['s']);b=line_of(f['e']-1)
        # forms must start at column 0 and end its line
        assert f['s']==starts[a], (f['name'],'not at col 0')
        rest=src[f['e']:starts[b+1]-1] if b+1<len(starts) else src[f['e']:]
        assert rest.strip()=='' or rest.strip().startswith(';'),(f['name'],'trailing',rest)
        # attached comment block above (contiguous ;; lines, no blank)
        c=a-1
        while c>=0 and L[c].startswith(';'):c-=1
        for k in range(c+1,b+1):del_lines.add(k)
        names_done.append(f['name'])
print(len(names_done),'forms',len(del_lines),'lines')
# declares: drop dead names from declare forms
out=[l for i,l in enumerate(L) if i not in del_lines]
text='\n'.join(out)
fr=scan(text)
res=[];pos=0
for s,e in fr:
    t=text[s:e]
    if t.startswith('(declare'):
        toks=SYM.findall(t[len('(declare'):-1])
        keep=[x for x in toks if x not in dead]
        if len(keep)!=len(toks):
            # preserve the original line wrapping loosely: rewrap at ~118 cols
            lines=[];cur='(declare'
            for x in keep:
                if len(cur)+1+len(x)>118:lines.append(cur);cur='        '+x
                else:cur+=' '+x
            lines.append(cur)
            t='\n'.join(lines)+')'
    res.append(text[pos:s]);res.append(t);pos=e
res.append(text[pos:])
text=''.join(res)
open('../../src/vs/core.vs','w').write(text)
json.dump(sorted(names_done),open('u6deleted.json','w'))
