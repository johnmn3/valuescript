import sys, re
# the unqualified symbols a form names that are top-level defs of its file (to declare them for THE SESSION), minus the
# form's own name and its locals as far as a token scan can tell (a declare of a name that is a local is harmless)
src = open(sys.argv[1], encoding='utf-8').read()
form = open(sys.argv[2], encoding='utf-8').read()
own = sys.argv[3]
defs = set(re.findall(r'^\((?:defn-?|def)\s+([^\s\[\]()]+)', src, re.M))
code = re.sub(r';[^\n]*', '', re.sub(r'"(?:\\.|[^"\\])*"', '""', form))
toks = set(re.findall(r'[^\s()\[\]{}"\']+', code))
print(' '.join(sorted(t for t in toks if t in defs and t != own)))
