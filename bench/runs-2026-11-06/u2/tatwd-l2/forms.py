# forms.py <file> <first-line-prefix>... : print each top-level form whose first line starts with the prefix, exactly as
# in the file (a char-level scan: strings across lines, ;; comments and \x char literals honoured)
import sys
def form_at(L, i):
    src = '\n'.join(L[i:]); d = 0; k = 0; n = len(src)
    while k < n:
        c = src[k]
        if c == ';':
            while k < n and src[k] != '\n': k += 1
            continue
        if c == '"':
            k += 1
            while k < n and src[k] != '"': k += 2 if src[k] == '\\' else 1
            k += 1; continue
        if c == '\\': k += 2; continue
        if c in '([{': d += 1
        elif c in ')]}':
            d -= 1
            if d == 0: return src[:k + 1]
        k += 1
    raise SystemExit("forms: unbalanced form at line %d" % (i + 1))
def main():
    L = open(sys.argv[1], encoding='utf-8').read().split('\n')
    for pre in sys.argv[2:]:
        hits = [k for k, l in enumerate(L) if l.startswith(pre)]
        if len(hits) != 1:
            print(f";; FORMS: {pre!r} matched {len(hits)} lines", file=sys.stderr); sys.exit(1)
        print(form_at(L, hits[0])); print()
if __name__ == "__main__": main()
