# mkab.py <final.spec> <core.vs.before> <out.spec> : THE A/B request — core.vs as this lane leaves it (mkspec.py's NEW
# forms), plus lane CORE's own prog--reduce--3 (the file before this lane) compiled beside it as `old-reduce3`, then each
# source reduced by both, alternating, in one session (the box is shared: alternating keeps the two under one load)
import sys, re, os
HERE = os.path.dirname(os.path.abspath(sys.argv[0]))
sys.path.insert(0, HERE + '/../core')
from forms import form_at
exec(open(HERE + '/mkspec.py').read().split("open(sys.argv[2], 'w'")[0].replace('final = [l.rstrip', 'final = [l.rstrip', 1), globals())
L = open(sys.argv[2], encoding='utf-8').read().split('\n')
hits = [k for k, l in enumerate(L) if l.startswith('(defn prog--reduce--3 [f init c]')]
assert len(hits) == 1
old = form_at(L, hits[0]).replace('(defn prog--reduce--3 [f init c]', '(defn old-reduce3 [f init c]', 1)
assert '\\n' not in old and '\n\n' not in old
OLD = 'RAW ' + old.replace('\n', '\\n') + '\\n(str (old-reduce3 (fn [a x] (+ a x)) 0 [1 2 3]))'
user_start = new.index('NS user')
AB = [
 'RAW (def cst (vs.core/prog--constantly--1 0))\\n(def cst5 (vs.core/prog--constantly--1 5))\\n(def v100k (vs.core/prog--vec--1 (vs.core/prog--range--1 100000)))\\n(defn sr [th] (vs.core/ses-run th))\\n(defn ord3 [f i c] (vs.core/old-reduce3 f i c))\\n(defn stopn [n] (fn [a x] (if (< a n) (+ a 1) (red a))))\\n(pr-str [(count v100k) (cst 1 2) (ord3 my+ 0 [1 2 3])])',
 'RAW (pr-str [:AB-RANGE-OLD (sr (fn [] (ord3 cst 0 (vs.core/prog--range--1 100000))))])',
 'RAW (pr-str [:AB-RANGE-NEW (sr (fn [] (rd3 cst 0 (vs.core/prog--range--1 100000))))])',
 'RAW (pr-str [:AB-RANGE-OLD (sr (fn [] (ord3 cst 0 (vs.core/prog--range--1 100000))))])',
 'RAW (pr-str [:AB-RANGE-NEW (sr (fn [] (rd3 cst 0 (vs.core/prog--range--1 100000))))])',
 'RAW (pr-str [:AB-VEC-OLD (sr (fn [] (ord3 cst 0 v100k)))])',
 'RAW (pr-str [:AB-VEC-NEW (sr (fn [] (rd3 cst 0 v100k)))])',
 'RAW (pr-str [:AB-VEC-OLD (sr (fn [] (ord3 cst 0 v100k)))])',
 'RAW (pr-str [:AB-VEC-NEW (sr (fn [] (rd3 cst 0 v100k)))])',
 'RAW (def pcells (tk 100000 (vs.core/prog--repeat--1 7)))\\n(def ccells (vs.core/prog--map cst5 v100k))\\n(pr-str [(rd3 cst 0 pcells) (rd3 cst 0 ccells) (count pcells) (count ccells)])',
 'RAW (pr-str [:AB-PCELLS-OLD (sr (fn [] (ord3 cst 0 pcells)))])',
 'RAW (pr-str [:AB-PCELLS-NEW (sr (fn [] (rd3 cst 0 pcells)))])',
 'RAW (pr-str [:AB-PCELLS-OLD (sr (fn [] (ord3 cst 0 pcells)))])',
 'RAW (pr-str [:AB-PCELLS-NEW (sr (fn [] (rd3 cst 0 pcells)))])',
 'RAW (pr-str [:AB-CCELLS-OLD (sr (fn [] (ord3 cst 0 ccells)))])',
 'RAW (pr-str [:AB-CCELLS-NEW (sr (fn [] (rd3 cst 0 ccells)))])',
 'RAW (pr-str [:AB-CCELLS-OLD (sr (fn [] (ord3 cst 0 ccells)))])',
 'RAW (pr-str [:AB-CCELLS-NEW (sr (fn [] (rd3 cst 0 ccells)))])',
 'RAW (pr-str [:AB-ITER-OLD (sr (fn [] (ord3 (stopn 10000) 0 (vs.core/prog--iterate--2 cst5 0))))])',
 'RAW (pr-str [:AB-ITER-NEW (sr (fn [] (rd3 (stopn 10000) 0 (vs.core/prog--iterate--2 cst5 0))))])',
 'RAW (pr-str [:AB-COUNT-OLD (sr (fn [] (ord3 (stopn 10000) 0 (vs.core/prog--range--0))))])',
 'RAW (pr-str [:AB-COUNT-NEW (sr (fn [] (rd3 (stopn 10000) 0 (vs.core/prog--range--0))))])',
 'RAW (pr-str [:AB-CYCLE-OLD (sr (fn [] (ord3 (stopn 10000) 0 (vs.core/prog--cycle--1 (vs.core/prog--map cst5 [1 2 3])))))])',
 'RAW (pr-str [:AB-CYCLE-NEW (sr (fn [] (rd3 (stopn 10000) 0 (vs.core/prog--cycle--1 (vs.core/prog--map cst5 [1 2 3])))))])',
 'RAW (pr-str [:AB-RING-OLD (sr (fn [] (ord3 (stopn 10000) 0 (vs.core/prog--cycle--1 [1 2 3]))))])',
 'RAW (pr-str [:AB-RING-NEW (sr (fn [] (rd3 (stopn 10000) 0 (vs.core/prog--cycle--1 [1 2 3]))))])',
 'RAW (pr-str [:AB-STOPFN-ONLY (sr (fn [] (rd3 (stopn 10000) 0 (vs.core/prog--range--1 20000))))])',
]
SQ = [l for l in new if l.startswith('RAW (defn sq [c]')]
assert len(SQ) == 1
out = new[:user_start] + [OLD] + new[user_start:user_start + 2] + SQ + AB
open(sys.argv[3], 'w', encoding='utf-8').write('\n'.join(out) + '\n')
print(len(out))
