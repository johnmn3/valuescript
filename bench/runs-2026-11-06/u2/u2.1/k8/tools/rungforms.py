import re, sys
# corpus defns that call a RUNG VALUE op by its vs.core name (a language namespace spells its own numerics intrinsically, so
# only an explicit num-* call can make a corpus frame a rung frame), and whether the same body holds an intrinsic numeric
# call (w5-rung-scan mode 2 vetoes the frame then) — a token scan, comments and strings stripped
RUNG = ['num-add','num-sub','num-mul','num-inc','num-dec','num-uadd','num-usub','num-umul','num-uinc','num-udec','num-band',
        'num-bor','num-bxor','num-bandn','num-shl','num-shr','num-ushr','num-bnot','num-long','num-uint','num-umul-int','num-rem',
        'num-quot','num-mod','num-min','num-max']
INTR = ['+','-','*','<','>','<=','>=','=','not=','inc','dec','zero?','pos?','neg?','even?','odd?','bit-and','bit-or','bit-xor',
        'bit-shift-left','bit-shift-right','unsigned-bit-shift-right','quot','rem','mod','min','max','/']
def forms(path):
    out, cur = [], None
    for line in open(path, encoding='utf-8').read().split('\n'):
        if line.startswith('('):
            if cur is not None: out.append(cur)
            cur = [line]
        elif cur is not None: cur.append(line)
    if cur is not None: out.append(cur)
    return ['\n'.join(f) for f in out]
for path in sys.argv[1:]:
    for f in forms(path):
        code = re.sub(r';[^\n]*', '', re.sub(r'"(?:\\.|[^"\\])*"', '""', f))
        heads = re.findall(r'\(\s*([^\s()\[\]{}"]+)', code)
        rung = sorted(set(h.split('/')[-1] for h in heads if h.split('/')[-1] in RUNG and (h.startswith('vs.core/') or '/' not in h)))
        if not rung: continue
        intr = sorted(set(h for h in heads if h in INTR))
        name = re.match(r'\((?:defn-?|def)\s+(\S+)', f)
        print(f"{path.split('/')[-1]}\t{name.group(1) if name else f[:40]!r}\trung={','.join(rung)}\tintrinsic={','.join(intr) or '-'}")
