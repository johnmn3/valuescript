# mkreq.py <core.vs> <spec> : build THE SESSION request text from core.vs's own forms (verbatim) — the spec lists, one a
# line, `FORM <first-line-prefix> ||| <install call>` or `RAW <text>` (a block as written) or `NS <ns>`; blank lines in a
# RAW text are not allowed (a block ends at a blank line). The forms' sibling names (prog-/rt-/… prefixes) that no FORM
# defines are declared first, as THE SESSION resolves only what it compiled.
import sys, re
sys.path.insert(0, sys.argv[0].rsplit('/', 1)[0])
from forms import form_at
L = open(sys.argv[1], encoding='utf-8').read().split('\n')
spec = [l.rstrip('\n') for l in open(sys.argv[2], encoding='utf-8') if l.strip() and not l.startswith('#')]
PFX = ('prog-', 'rt-', '-c2-', 'lazy-', 'line-range', 'vs-', 'print-', 'coll-', 'num-', 'set-defer', 'carrier-',
       '-atom', '-volatile', 'quote-not-object?', 'type-byte', 'strict-equal?', 'js-typeof', 'char-code-at-0',
       'vector-count', 'vector-nth-arm', 'bw-', 'cons-cell', 'host-')
blocks = []; defined = set(); refs = []
SUBST = [('(rt-afn ', '(ses-rt-afn '), ('(frame-create ', '(ses-frame-create ')]
def names(t):
    body = re.sub(r'"(\\.|[^"\\])*"', '""', '\n'.join(x.split(';;')[0] for x in t.split('\n')))
    return re.findall(r'(?<![\w\-?!*+<>=./:])([A-Za-z_*\-][\w*+!?<>=\-]*)', body)
for s in spec:
    kind, _, rest = s.partition(' ')
    if kind == 'FORM':
        pre, _, call = rest.partition(' ||| ')
        hits = [k for k, l in enumerate(L) if l.startswith(pre)]
        if len(hits) != 1: sys.exit(f"mkreq: {pre!r} matched {len(hits)}")
        f = form_at(L, hits[0])
        if '\n\n' in f: sys.exit(f"mkreq: blank line inside {pre!r}")
        m = re.match(r'\(defn-?\s+(\S+)', f); defined.add(m.group(1))
        # THE SESSION's two doubles: the kernel rows this dev image lacks, renamed in the sent text only
        for a, b in SUBST: f = f.replace(a, b)
        refs += names(f + '\n' + call)
        blocks.append(('form', f + ('\n' + call if call else '')))
    elif kind == 'RAW':
        t = rest.replace('\\n', '\n'); refs += names(t)
        blocks.append(('raw', t))
    elif kind == 'NS':
        blocks.append(('ns', f"(in-ns (quote {rest}))"))
decl = sorted({r for r in refs if r.startswith(PFX) and r not in ('rt-afn',)} | {'ses-rt-afn', 'ses-frame-create'})
out = []
first_ns = True
for k, b in blocks:
    out.append(b)
    if k == 'ns' and first_ns:
        out.append('(declare ' + ' '.join(decl) + ')'); first_ns = False
print('\n\n'.join(out))
