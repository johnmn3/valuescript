# mkab.py <old core.vs> <new core.vs> <rows-file> <out.req> : the A/B request — the lane's new forms (renamed new-*) and the
# file-before's (renamed old-*) compiled side by side in one session, then the rows file's blocks (user ns)
import sys, re, os
sys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])))
from forms import form_at
def get(path, pre):
    L = open(path, encoding='utf-8').read().split('\n')
    h = [k for k, l in enumerate(L) if l.startswith(pre)]
    assert len(h) == 1, (path, pre, len(h))
    f = form_at(L, h[0]); assert '\n\n' not in f, pre
    return f
OLD, NEW = sys.argv[1], sys.argv[2]
forms = []
forms.append(get(OLD, '(defn prog--reduce--3 ').replace('(defn prog--reduce--3 ', '(defn old-reduce3 ', 1))
forms.append(get(OLD, '(defn prog--reduce--2 ').replace('(defn prog--reduce--2 ', '(defn old-reduce2 ', 1).replace('(prog--reduce--3 ', '(old-reduce3 '))
forms.append('(defn old-re-seq [re s] (rt-re-seq re s))')
for p in ['(defn prog-h-str-cw ', '(defn prog-h-str-char ', '(defn prog-h-reduce-str ', '(defn prog-h-reduce-list ',
          '(defn prog-h-re-seq-step ']:
    forms.append(get(NEW, p))
forms.append(get(NEW, '(defn prog--reduce--3 ').replace('(defn prog--reduce--3 ', '(defn new-reduce3 ', 1))
forms.append(get(NEW, '(defn prog--reduce--2 ').replace('(defn prog--reduce--2 ', '(defn new-reduce2 ', 1).replace('(prog--reduce--3 ', '(new-reduce3 '))
forms.append(get(NEW, '(defn prog--re-seq--2 ').replace('(defn prog--re-seq--2 ', '(defn new-re-seq ', 1))
defined = {re.match(r'\(defn-?\s+(\S+)', f).group(1) for f in forms}
txt = '\n'.join(forms)
body = re.sub(r'"(\\.|[^"\\])*"', '""', '\n'.join(x.split(';;')[0] for x in txt.split('\n')))
refs = set(re.findall(r'(?<![\w\-?!*+<>=./:])((?:rt-|prog-|prog--|lazy-|line-range|file-range|flat-map|vs-)[\w*+!?<>=\-]*)', body))
decl = sorted(r for r in refs if r not in defined)
SES = ('(defn ses-bs [c] (if (= c 15) 0 (rt-class-block-size c)))\n'
       '(defn ses-lap [] (let [s (rt-alloc-track-stop)] (let [b (loop [c 0 a 0] (if (< c 15) (recur (+ c 1) (+ a (* (rt-kstat-at s c) (ses-bs c)))) a))] (rt-kstat-free s) (rt-alloc-track-start) b)))\n'
       '(defn ses-run [thunk] (let [_ (ses-lap) t0 (rt-num (rt-nano-time)) r (thunk) t1 (rt-num (rt-nano-time)) b (ses-lap)] (str "us=" (quot (- t1 t0) 1000) " B=" b " r=" r)))\n'
       '(str (ses-lap) " lap")')
out = ["(in-ns 'vs.core)",
       '(declare ' + ' '.join(decl + ['rt-alloc-track-stop', 'rt-alloc-track-start', 'rt-kstat-at', 'rt-kstat-free',
                                     'rt-class-block-size', 'rt-nano-time', 'rt-num']) + ')',
       SES]
for f in forms:
    n = re.match(r'\(defn-?\s+(\S+)', f).group(1)
    out.append(f + f'\n(str "ok {n}")')
out.append("(in-ns 'user)")
out += [b.strip('\n') for b in open(sys.argv[3], encoding='utf-8').read().split('\n----\n') if b.strip()]
open(sys.argv[4], 'w', encoding='utf-8').write('\n----\n'.join(out) + '\n')
print(len(out), 'blocks;', len(decl), 'declared')
