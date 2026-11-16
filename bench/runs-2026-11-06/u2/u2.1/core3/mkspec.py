# mkspec.py <final.spec> <out-new-timing.spec> <out-base-timing.spec> <out-new-fixtures.spec> : lane CORE-3's two THE SESSION specs — NEW (core.vs as this lane
# leaves it: lane CORE's forms with this lane's changed ones substituted, this lane's new ones inserted before their first
# caller, prog-h-cat-step dropped) and BASE (lane CORE's final.spec as it ran, for core.vs before this lane) — both followed
# by the SAME timing / allocation fixtures (TIMING below), so each figure is read under one session's conditions
import sys
final = [l.rstrip('\n') for l in open(sys.argv[1], encoding='utf-8')]
SES_FC = ('RAW (defn ses-frame-create [tk n] (let [b (if (< n 3) (lazy-cell nil nil) (prog-h-lzccs nil nil 0 0 nil))] '
          '(frame-set-slot-int b -6 tk) (frame-set-slot-int b -4 (bit-xor tk -1)) (frame-set-slot-int b -2 n) '
          '(frame-set-slot-offset b 0 nil) b))\\n(str (frame-count (ses-frame-create 1364417100 8)) " " '
          '(lazy-tag (ses-frame-create 1145259090 1)))')
SES_LAP = ('RAW (defn ses-bs [c] (if (= c 15) 0 (rt-class-block-size c)))\\n(defn ses-lap [] (let [s (rt-alloc-track-stop)] '
           '(let [b (loop [c 0 a 0] (if (< c 15) (recur (+ c 1) (+ a (* (rt-kstat-at s c) (ses-bs c)))) a))] (rt-kstat-free s) '
           '(rt-alloc-track-start) b)))\\n(defn ses-run [thunk] (let [_ (ses-lap) t0 (rt-num (rt-nano-time)) r (thunk) '
           't1 (rt-num (rt-nano-time)) b (ses-lap)] (str "us=" (quot (- t1 t0) 1000) " B=" b " r=" r)))\\n(str (ses-lap) " lap")')
GEN = [
 'FORM (defn lazy-seq-gen [thunk cname kind p q r] ||| (str (frame-count (lazy-seq-gen (fn [] nil) "X" 1 5 2 3)) " " (frame-slot-int (lazy-seq-gen (fn [] nil) "X" 1 5 2 3) 6) " " (lazy-seq? (lazy-seq-gen (fn [] nil) "X" 1 5 2 3)))',
 'FORM (defn prog-h-gen-force [a u v] ||| (str "gf")',
 'FORM (defn lazy-seq-gen-v [thunk cname kind u v] ||| (let [v [1 2] c (lazy-seq-gen-v (fn [] nil) "X" 3 v 7)] (str (= (rt-addr (frame-slot-offset c 5)) (rt-addr v)) " " (frame-slot-offset c 6) " " (frame-slot-int c 4)))',
 'FORM (defn prog-h-gen-kind [c] ||| (str (prog-h-gen-kind (lazy-seq-gen (fn [] nil) "X" 2 0 0 0)) (prog-h-gen-kind 5) (prog-h-gen-kind (lazy-seq* (fn [] nil))))',
 'FORM (defn prog-h-reduce-range [f init c seeded] ||| (str (prog-h-reduce-range (fn [a x] (+ a x)) 0 (lazy-seq-gen (fn [] nil) "X" 1 0 1 10) true) " " (prog-h-reduce-range (fn [a x] (+ a x)) nil (lazy-seq-gen (fn [] nil) "X" 1 10 -2 5) false))',
 'FORM (defn prog-h-reduce-count [f init c seeded] ||| (str (prog-h-reduce-count (fn [a x] (if (> x 4) (prog--reduced--1 a) (+ a x))) 0 (lazy-seq-gen (fn [] nil) "X" 2 0 0 0) true))',
 'FORM (defn prog-h-reduce-iterate [f init c seeded] ||| (str (prog-h-reduce-iterate (fn [a x] (if (> x 4) (prog--reduced--1 a) (+ a x))) 0 (lazy-seq-gen-v (fn [] nil) "X" 3 (fn [x] (+ x 1)) 0) true))',
 'FORM (defn prog-h-cycle-next [s s0] ||| (str "cn")',
 'FORM (defn prog-h-reduce-cycle [f init c seeded] ||| (str (prog-h-reduce-cycle (fn [a x] (if (> (rt-count a) 4) (prog--reduced--1 a) (rt-vconj a x))) [] (lazy-seq-gen-v (fn [] nil) "X" 4 (prog--seq [1 2]) nil) true))',
 'FORM (defn prog-h-reduce-gen [f init c seeded] ||| (str (prog-h-reduce-gen (fn [a x] (+ a x)) 0 (lazy-seq-gen (fn [] nil) "X" 1 0 1 10) true))',
]
SP_PRE = [
 'FORM (defn prog-h-hof-stages [x] ||| (str (rt-hof-len (prog-h-hof-stages (fn [rf] rf))) " " (rt-xf-kind (rt-hof-at (prog-h-hof-stages (fn [rf] rf)) 0 0)))',
 'FORM (defn prog-h-hof-comp [a b] ||| (str (rt-xf? (prog-h-hof-comp (prog--map--1 (fn [x] x)) (fn [rf] rf))) (rt-xf? (prog-h-hof-comp (fn [x] x) (fn [x] x))))',
 'FORM (defn prog-h-hof-xfprep [sg j0 n] ||| (str (rt-hof-len (prog-h-hof-xfprep (rt-accpush (rt-accpush (rt-accnew) (rt-xf-new 1 (fn [x] x))) (rt-xf-new 2 (fn [x] x))) 1 2)))',
 'FORM (defn prog-h-xf-fnstage-before [sg j] ||| (str (prog-h-xf-fnstage-before (prog-h-hof-stages (prog-h-hof-comp (fn [rf] rf) (prog--map--1 (fn [x] x)))) 2))',
]
SP_POST_RUN = [
 'FORM (defn prog-h-xf-plain? [xf] ||| (str (prog-h-xf-plain? (prog--map--1 (fn [x] x))) (prog-h-xf-plain? (prog-h-hof-comp (prog--map--1 (fn [x] x)) (fn [rf] rf))))',
]
SEGFN = 'FORM (defn prog-h-xf-segfn [r] ||| (str (rt-call2 (prog-h-xf-segfn (prog-h-xf-run (rt-xf-new 1 (fn [x] (+ x 1))) (fn [a x] (+ a x)))) 0 1))'
SEQAMP = 'FORM (defn prog--sequence--& [v] ||| (str (rt-hof-len (rt-items (prog--sequence--& [(prog--map--1 (fn [a b] (+ a b))) [1 2] [3 4]]))))'
RANGE = [
 'FORM (defn prog-h-i32? [x] ||| (str (prog-h-i32? 5) (prog-h-i32? 2147483648) (prog-h-i32? -2147483648))',
 'FORM (defn prog-h-range-i32? [a s n] ||| (str (prog-h-range-i32? 0 1 10) (prog-h-range-i32? 2147483640 1 10))',
 'FORM (defn prog-h-range-seq [thunk a s n] ||| (str (prog-h-gen-kind (prog-h-range-seq (fn [] nil) 0 1 10)) (prog-h-gen-kind (prog-h-range-seq (fn [] nil) 2147483640 1 10)))',
 'FORM (defn prog-h-coll-range [a b s] ||| (str (prog-h-gen-kind (prog-h-coll-range 0 10 1)) " " (prog--reduce--3 (fn [a x] (+ a x)) 0 (prog-h-coll-range 0 10 1)))',
 'FORM (defn prog-h-lzrange [a s j n] ||| (let [c (prog-h-lzrange 0 1 0 40) t (loop [s c i 0] (if (< i 31) (recur (rt-cell-rest s) (+ i 1)) (rt-cell-rest s)))] (str (prog-h-gen-kind t) " " (frame-slot-int t 5) " " (frame-slot-int t 7) " " (prog--reduce--3 (fn [a x] (+ a x)) 0 t)))',
 'FORM (defn prog-h-coll-count-from [n] ||| (str (prog-h-gen-kind (prog-h-coll-count-from 0)) (prog-h-gen-kind (prog-h-coll-count-from 3000000000)))',
 'FORM (defn prog--iterate--2 [f x] ||| (str (prog-h-gen-kind (prog--iterate--2 (fn [x] (+ x 1)) 0)) " " (prog--first (prog--iterate--2 (fn [x] (+ x 1)) 5)))',
 'FORM (defn prog--cycle--1 [coll] ||| (str (prog-h-gen-kind (prog--cycle--1 (prog--map (fn [x] x) [1 2]))) (prog-h-gen-kind (prog--cycle--1 [1 2])))',
]
# the timing / allocation fixtures, identical in both runs (user ns, after final.spec's helpers): cst / cst5 are image
# fn objects (constantly), so a step costs the reduce's own machinery, not a session fn's call (core3.md §0)
TIMING = [
 'RAW (def cst (vs.core/prog--constantly--1 0))\\n(def cst5 (vs.core/prog--constantly--1 5))\\n(def v100k (vs.core/prog--vec--1 (vs.core/prog--range--1 100000)))\\n(defn sr [th] (vs.core/ses-run th))\\n(pr-str [(count v100k) (cst 1 2)])',
 'RAW (pr-str [:T-RANGE-1E5 (sr (fn [] (rd3 cst 0 (vs.core/prog--range--1 100000))))])',
 'RAW (pr-str [:T-VEC-1E5 (sr (fn [] (rd3 cst 0 v100k)))])',
 'RAW (pr-str [:T-RANGE-1E5-B (sr (fn [] (rd3 cst 0 (vs.core/prog--range--1 100000))))])',
 'RAW (pr-str [:T-VEC-1E5-B (sr (fn [] (rd3 cst 0 v100k)))])',
 'RAW (pr-str [:T-RANGE2-1E5 (sr (fn [] (rd2 cst (vs.core/prog--range--3 0 200000 2))))])',
 'RAW (pr-str [:T-ITER-1E5 (sr (fn [] (vs.core/prog--transduce--4 (take 100000) cst 0 (vs.core/prog--iterate--2 cst5 0))))])',
 'RAW (pr-str [:T-COUNTFROM-1E5 (sr (fn [] (vs.core/prog--transduce--4 (take 100000) cst 0 (vs.core/prog--range--0))))])',
 'RAW (pr-str [:T-CYCLE-VEC-1E5 (sr (fn [] (vs.core/prog--transduce--4 (take 100000) cst 0 (vs.core/prog--cycle--1 [1 2 3]))))])',
 'RAW (pr-str [:T-CYCLE-LAZY-1E5 (sr (fn [] (vs.core/prog--transduce--4 (take 100000) cst 0 (vs.core/prog--cycle--1 (vs.core/prog--map cst5 [1 2 3])))))])',
 'RAW (pr-str [:T-REPEAT-1E5 (sr (fn [] (vs.core/prog--transduce--4 (take 100000) cst 0 (vs.core/prog--repeat--1 7))))])',
 'RAW (pr-str [:T-TAKE-CELLS-1E5 (sr (fn [] (rd3 cst 0 (tk 100000 (vs.core/prog--repeat--1 7)))))])',
 'RAW (pr-str [:T-CHUNK-CELLS-1E5 (sr (fn [] (rd3 cst 0 (vs.core/prog--map cst5 v100k))))])',
 'RAW (pr-str [:T-MAPCAT-XF-1E4 (sr (fn [] (vs.core/prog--transduce--4 (mapcat (fn [i] [i i])) cst 0 (vs.core/prog--range--1 10000))))])',
 'RAW (pr-str [:T-CAT-XF-1E4 (sr (fn [] (vs.core/prog--transduce--4 (vs.core/prog--comp--2 (map (fn [i] [i i])) catx) cst 0 (vs.core/prog--range--1 10000))))])',
 'RAW (pr-str [:T-XF-1E4 (sr (fn [] (vs.core/prog--transduce--4 (vs.core/prog--comp--2 (filter my-odd?) (map my-inc)) cst 0 (vs.core/prog--range--1 10000))))])',
 'RAW (pr-str [:T-USER-XF-1E4 (sr (fn [] (vs.core/prog--transduce--4 (vs.core/prog--comp--2 (filter my-odd?) (fn [rf] (afn [0 (fn [] (rf)) 1 (fn [a] (rf a)) 2 (fn [a x] (rf a (my-inc x)))]))) cst 0 (vs.core/prog--range--1 10000))))])',
]
def find(prefix):
    hits = [i for i, l in enumerate(final) if l.startswith('FORM ' + prefix)]
    assert len(hits) == 1, prefix
    return hits[0]
base = list(final)
new = []
for l in final:
    if l.startswith('RAW (defn ses-frame-create'):
        new.append(SES_FC); continue
    if l.startswith('RAW (defn ses-rt-afn'):
        new.append(l); new.append(SES_LAP); continue
    if l.startswith('FORM (defn prog--reduce--3 [f init c]'):
        new += GEN; new.append(l); continue   # after lane CORE's reduced forms: the install calls stop on an RDCD frame
    if l.startswith('FORM (defn prog-h-xf-run [d rf]'):
        new += SP_PRE; new.append(l); new += SP_POST_RUN; continue
    if l.startswith('FORM (defn prog-h-xf-stepfn [d rf]'):
        new.append(SEGFN); new.append(l); continue
    if l.startswith('FORM (defn prog--sequence--2 [xf c]'):
        new.append(l); new.append(SEQAMP); continue
    if l.startswith('FORM (defn prog-h-cat-step'):
        continue   # deleted by this lane
    if l == 'NS user':
        new += RANGE; new.append(l); continue
    new.append(l)
# BASE: final.spec as it ran, plus the lap helpers before the user ns
b2 = []
for l in base:
    if l.startswith('RAW (defn ses-rt-afn'):
        b2.append(l); b2.append(SES_LAP); continue
    b2.append(l)
# user-ns fixtures end at final.spec's last line; both get the same TIMING after them
open(sys.argv[2], 'w', encoding='utf-8').write('\n'.join(new + TIMING) + '\n')
open(sys.argv[3], 'w', encoding='utf-8').write('\n'.join(b2 + TIMING) + '\n')
print(len(new) + len(TIMING), len(b2) + len(TIMING))

# ── the correctness fixtures of this lane (user ns; NEW only): FIX, after final.spec's fixtures (which re-run as they are)
FIX = [
 'RAW (defn gk [c] (vs.core/prog-h-gen-kind c))\\n(defn r0 [] (vs.core/prog--range--0))\\n(defn r1 [b] (vs.core/prog--range--1 b))\\n(defn r2 [a b] (vs.core/prog--range--2 a b))\\n(defn r3 [a b s] (vs.core/prog--range--3 a b s))\\n(defn it2 [f x] (vs.core/prog--iterate--2 f x))\\n(defn cy [c] (vs.core/prog--cycle--1 c))\\n(defn rp [x] (vs.core/prog--repeat--1 x))\\n(defn stop> [n] (fn [a x] (if (> x n) (red a) (+ a x))))\\n(defn upto [n] (fn [a x] (if (> (count a) n) (red a) (conj a x))))\\n(defn td4 [xf f i c] (vs.core/prog--transduce--4 xf f i c))\\n(def xfu2 (fn [rf] (afn [0 (fn [] (rf)) 1 (fn [r] (rf r)) 2 (fn [r x] (rf r (* 2 x)))])))\\n(pr-str [(gk (r1 3)) (rd3 my+ 0 (r1 3))])',
 'RAW (pr-str [:GK (gk (r1 10)) (gk (r3 10 0 -2)) (gk (r2 2147483640 2147483650)) (gk (r1 2000000)) (gk (r0)) (gk (it2 my-inc 0)) (gk (cy (map my-inc [1 2]))) (gk (cy [1 2])) (gk (rp 1)) (gk (r1 0))])',
 'RAW (pr-str [:RV (rd3 my-conj [] (r1 5)) (rd2 my+ (r1 10)) (rd3 my+ 0 (r3 0 10 3)) (rd3 my+ 0 (r3 10 0 -2)) (rd2 my+ (r1 0)) (rd3 my+ 7 (r1 0)) (rd2 my+ (r1 1)) (rd3 my-conj [] (r2 -3 3)) (rd3 my+ 0 (r2 2147483640 2147483647)) (rd3 my+ 0 (r2 2147483640 2147483650))])',
 'RAW (pr-str [:RSEQ (= (rd3 my-conj [] (r1 50)) (rd3 my-conj [] (sq (r1 50)))) (= (rd3 my-conj [] (r3 100 -100 -7)) (rd3 my-conj [] (sq (r3 100 -100 -7)))) (= (rd2 my+ (r3 5 50 5)) (rd2 my+ (sq (r3 5 50 5)))) (let [r (r1 50)] (sq r) [(rd3 my+ 0 r) (count (sq r)) (rd3 my+ 0 r)])])',
 'RAW (pr-str [:RRED (rd3 (stop> 4) 0 (r1 100)) (rd2 (fn [a x] (if (= x 2) (red a) (+ a x))) (r1 10)) (rd3 (fn [a x] (red :s)) 0 (r1 3))])',
 'RAW (pr-str [:RBIG (gk (r1 2000000)) (rd3 (stop> 6) 0 (r3 0 3000000 2)) (rd2 (fn [a x] (if (> x 3) (red a) (+ a x))) (r1 2000000)) (vs.core/prog--first (r1 2000000)) (sq (tk 3 (r1 2000000)))])',
 'RAW (pr-str [:R0 (rd3 (stop> 4) 0 (r0)) (rd2 (stop> 4) (r0)) (rd3 (stop> 4) 0 (vs.core/prog--rest (r0))) (gk (vs.core/prog--rest (r0))) (sq (tk 3 (r0)))])',
 'RAW (pr-str (let [n (atom 0) g (fn [x] (bump! n) (my-inc x)) it (it2 g 0) r (rd3 (fn [a x] (if (= x 3) (red a) (+ a x))) 0 it) c1 @n f1 (vs.core/prog--first it) s2 (vs.core/prog--vec--1 (tk 3 it)) c2 @n] [:IT r c1 f1 s2 c2]))',
 'RAW (pr-str [:IT2 (rd2 (stop> 4) (it2 my-inc 0)) (rd2 (fn [a x] (red [a x])) (it2 my-inc 7))])',
 'RAW (pr-str [:CY (rd3 (upto 4) [] (cy (map my-inc [1 2]))) (rd2 (fn [a x] (if (> a 6) (red a) (+ a x))) (cy (map my-inc [1 2]))) (sq (tk 5 (cy (map my-inc [1 2])))) (rd3 (upto 4) [] (cy [1 2 3])) (rd3 (upto 2) [] (rp :y))])',
 'RAW (pr-str (let [n (atom 0) s (map (fn [x] (bump! n) x) (list 1 2 3)) c (cy s) r (rd3 (upto 7) [] c)] [:CY-N r @n]))',
 'RAW (pr-str [:CLS (vs.core/prog-h-lzclass (r1 10)) (vs.core/prog-h-lzclass (r0)) (vs.core/prog-h-lzclass (it2 my-inc 0)) (vs.core/prog-h-lzclass (cy (map my-inc [1]))) (sq (r1 3)) (vs.core/prog--chunked-seq?--1 (r1 10)) (count (r1 100)) (sq (tk 2 (it2 my-inc 5))) (sq (tk 4 (cy (map my-inc [1 2]))))])',
 'RAW (pr-str [:TG (td4 (take 3) my-conj [] (it2 my-inc 0)) (td4 (take 3) my-conj [] (r0)) (into3 [] (take 4) (cy (map my-inc [1 2]))) (td4 (vs.core/prog--comp--2 (map my-inc) (take 3)) my+ 0 (r1 100))])',
 'RAW (pr-str (let [xfu (fn [rf] (afn [0 (fn [] (rf)) 1 (fn [r] (rf r)) 2 (fn [r x] (rf r (* 2 x)))])) c1 (vs.core/prog--comp--2 (map my-inc) xfu) c2 (vs.core/prog--comp--2 xfu (map my-inc))] [:FS (vs.core/rt-xf? c1) (vs.core/rt-xf-kind c1) (td4 c1 my-conj [] [1 2 3]) (td4 c2 my-conj [] [1 2 3]) (td4 (vs.core/prog--comp--3 (map my-inc) xfu (take 2)) my-conj [] [1 2 3]) (into3 [] c1 [1 2 3]) (seq2 c1 [1 2 3]) (seq2 (vs.core/prog--comp--2 xfu (take 2)) [1 2 3])]))',
 'RAW (pr-str (do (reset! sp-cnt 0) (let [xf (fn [rf] (afn [0 (fn [] (rf)) 1 (fn [r] (bump! sp-cnt) (rf r)) 2 (fn [r x] (rf r x))])) a (into3 [] (vs.core/prog--comp--2 (map my-inc) xf) [1 2 3]) n1 @sp-cnt _ (reset! sp-cnt 0) b (into3 [] (vs.core/prog--comp--2 xf (partition-all 2)) [1 2 3]) n2 @sp-cnt _ (reset! sp-cnt 0) c (into3 [] (vs.core/prog--comp--2 (partition-all 2) xf) [1 2 3]) n3 @sp-cnt _ (reset! sp-cnt 0) d (td4 (vs.core/prog--comp--3 xf (map my-inc) xf) count-rf [] [1 2]) n4 @sp-cnt] [:FSC a n1 b n2 c n3 d n4])))',
 'RAW (pr-str [:FSH (td3 (vs.core/prog--comp--2 (map my-inc) (hw my-odd?)) my-conj [1 3 4]) (into3 [] (vs.core/prog--comp--2 (map my-inc) (hw my-odd?)) [1 3 5]) (into3 [] (vs.core/prog--comp--2 (hw my-odd?) (map my-inc)) [2 4 6])])',
 'RAW (pr-str [:CAT2 (td3 catx my-conj [[1 2] [3]]) (td4 (vs.core/prog--comp--2 (map (fn [i] [i i])) catx) my+ 0 (r1 5)) (td4 catx (vs.core/prog--completing--1 (fn [a x] (if (= x 3) (red a) (conj a x)))) [] [[1 2] [3 4]]) (td4 (vs.core/prog--comp--2 catx (take 3)) my-conj [] [(r0)]) (seq2 catx [[1 2] [3]]) (into3 [] (vs.core/prog--comp--2 catx (map my-inc)) [[1] [2 3]]) ((catx my-conj)) ((catx my-conj) [9])])',
 'RAW (pr-str [:FSM (((vs.core/prog--comp--2 (map sum&) xfu2) my-conj) [] 1 2 3) (((vs.core/prog--comp--2 xfu2 (map my-inc)) my-conj) [] 1)])',
 'RAW (pr-str [:FSE (vs.core/prog--eduction--& [(map my-inc) xfu2 [1 2 3]]) :FS2 (td4 xfu2 my-conj [] [1 2]) (td4 (vs.core/prog--comp--2 xfu2 xfu2) my-conj [] [1 2]) (vs.core/rt-xf? (vs.core/prog--comp--2 xfu2 xfu2))])',
 'RAW (pr-str [:FSQ (vs.core/prog--sequence--& [(vs.core/prog--comp--2 (map (fn [a b] (+ a b))) xfu2) [1 2] [10 20]])])',
 'RAW (pr-str [:FIRST (first (r1 10)) (vs.core/prog--first (r1 10)) (first (it2 my-inc 0)) (vs.core/prog--first (it2 my-inc 0)) (first (r0)) (vs.core/prog--first (r0)) (first (list 1 2)) (first (map my-inc [1 2])) (first [7 8])])',
 'RAW (pr-str [:SECOND (vs.core/prog--first (vs.core/prog--next (r1 10))) (vs.core/prog--first (vs.core/prog--next (it2 my-inc 0))) (vs.core/prog--first (vs.core/prog--next (vs.core/prog--next (r0)))) (vs.core/prog--first (vs.core/prog--nthrest (r1 2000000) 32))])',
]
open(sys.argv[4], 'w', encoding='utf-8').write('\n'.join(new + FIX) + '\n')
