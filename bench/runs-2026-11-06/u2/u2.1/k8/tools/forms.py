import sys, re
# print the text of named top-level forms of a source file (a top-level form starts at a column-0 '('), comments stripped of
# blank lines so a form stays one ses.sh block (ses.sh splits requests at blank lines)
def forms(path):
    out, cur = [], None
    for line in open(path, encoding='utf-8').read().split('\n'):
        if line.startswith('('):
            if cur is not None: out.append(cur)
            cur = [line]
        elif cur is not None: cur.append(line)
    if cur is not None: out.append(cur)
    return out
path = sys.argv[1]; names = sys.argv[2:]
fs = forms(path)
for nm in names:
    hit = [f for f in fs if re.match(r'\((defn-?|def|declare)\s+' + re.escape(nm) + r'(\s|$)', f[0])]
    if not hit: print(';; MISSING ' + nm, file=sys.stderr); continue
    f = hit[0]
    # drop trailing comment-only lines (they belong to the next form's header) and blank lines
    while f and (f[-1].strip() == '' or f[-1].lstrip().startswith(';')): f = f[:-1]
    print('\n'.join(l for l in f if l.strip() != ''))
