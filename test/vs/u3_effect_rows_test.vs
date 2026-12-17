;; vs-test-timeout: 120
;; gaps: TS-U3.1 TS-U3.2 TS-U3.8
(ns ts-u3-effect-rows-test
  "Unit 3 (docs/type-system/U3-effects-ownership.md §2.1, §2.5): every definition's effect row — its labels over
   alloc / read-cell / write-cell / throw / io / spawn / any, the cells it reaches through a parameter or a var, the
   parameters it calls — inferred from the source, masked for a cell its own frame owns, projected onto the purity
   gate's three answers (F1's f1-purity), and written as two record lines that read back to the same summary. Red
   until landing #19 (pair a0388bd686e1352b; moved here from test/xfail 2026-12-16): the shipped pair was linked before the U3 section of analyzer.vs existed (eo-infer-source, eo-summary,
   eo-purity, eo-purity-of-form, eo-lines, eo-parse-lines), so `vs test` resolves none of them; every deftest here
   passes with the section loaded into the dev-image session (docs/receipts/2026-12-11-type-system-u3 §10) and the
   file goes green on the first pair linked from records that carry the section. The purity gate still reads F1's
   roster and per-compile verdicts (vs.macros/purity-infer has no caller); F1 reading the projection is step 4."
  (:require [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def src
  (str "(ns u3.eff)\n"
       "(defn inc1 [x] (+ x 1))\n"
       "(defn add [v x] (conj v x))\n"
       "(defn printer [x] (println x))\n"
       "(defn thrower [x] (throw (ex-info \"e\" {:x x})))\n"
       "(defn spawner [] (future 1))\n"
       "(defn rd [a] @a)\n"
       "(defn wr [a x] (vswap! a conj x))\n"
       "(defn emit! [F x] (vswap! (:code F) conj x))\n"
       "(def log (atom []))\n"
       "(defn note! [x] (swap! log conj x))\n"
       "(defn hof [f xs] (mapv f xs))\n"
       "(defn incs [xs] (mapv inc xs))\n"
       "(defn prints [xs] (mapv println xs))\n"
       "(defn twice [x] (inc1 (inc1 x)))\n"
       "(defn app [g] (g 1))\n"
       "(declare later)\n"
       "(defn uses-later [x] (later x))\n"
       "(defn later [x] x)\n"
       "(def ^:dynamic *hook* identity)\n"
       "(defn uses-dyn [x] (*hook* x))\n"
       "(defn ^:redef soft [x] x)\n"
       "(defn uses-soft [x] (soft x))\n"
       "(defn q-vol [n] (let [v (volatile! 0)] (dotimes [i n] (vswap! v + i)) @v))\n"
       "(defn q-cellmap [n] (let [S {:sum (volatile! 0) :cnt (volatile! 0)}] (dotimes [i n] (vswap! (:sum S) + i) (vswap! (:cnt S) inc)) [@(:sum S) @(:cnt S)]))\n"
       "(defn ma ([x] (inc x)) ([x y] (println x y)))\n"))

(def sums (an/eo-infer-source src))
(defn- eff [nm] (:effect (an/eo-summary sums (str "u3.eff/" nm))))
(defn- labels [nm] (:labels (eff nm)))
(defn- purity [nm] (an/eo-purity (eff nm)))

(deftest representative-rows
  (is (= #{} (labels "inc1")))
  (is (= "pure" (purity "inc1")))
  (is (= #{:alloc} (labels "add")))
  (is (= "pure" (purity "add")) "allocation is no effect a reader can see")
  (is (contains? (labels "printer") :io))
  (is (= "impure" (purity "printer")))
  (is (contains? (labels "thrower") :throw))
  (is (= "impure" (purity "thrower")))
  (is (contains? (labels "spawner") :spawn))
  (is (= "impure" (purity "spawner")))
  (is (= #{:read-cell} (labels "rd")))
  (is (= "unknown" (purity "rd")) "a cell the frame does not own may be written by another thread")
  (is (= #{:alloc :write-cell} (labels "wr")))
  (is (= "impure" (purity "wr"))))

(deftest cells-through-params-and-vars
  (is (= #{[:r [:p 0]]} (:cells (eff "rd"))))
  (is (= #{[:w [:p 0]]} (:cells (eff "wr"))))
  (is (= #{[:w [:p 0 :code]]} (:cells (eff "emit!"))) "the cell reached from param 0 through :code")
  (is (= #{[:w [:g "u3.eff/log"]]} (:cells (eff "note!"))))
  (is (= "impure" (purity "note!"))))

(deftest latent-rows-instantiate-at-the-call
  (is (= #{0} (:latent (eff "hof"))) "hof calls its param 0")
  (is (= "unknown" (purity "hof")))
  (is (= #{:alloc} (labels "incs")) "mapv's latent row instantiated with inc's, which is empty")
  (is (= #{} (:latent (eff "incs"))))
  (is (contains? (labels "prints") :io) "instantiated with println's")
  (is (= "pure" (purity "twice")) "a user defn's summary decides its callers"))

(deftest unknown-callees-are-any
  (is (contains? (labels "app") :any) "a local call head")
  (is (contains? (labels "uses-later") :any) "a forward reference: no summary yet")
  (is (contains? (labels "uses-dyn") :any) "a ^:dynamic var may be rebound")
  (is (contains? (labels "uses-soft") :any) "a ^:redef var may be redefined")
  (doseq [nm ["app" "uses-later" "uses-dyn" "uses-soft"]]
    (testing nm (is (= "unknown" (purity nm))))))

(deftest a-frame-local-cell-is-masked
  ;; PLAN §6: the unshared atom is a cell whose effect row stays in its frame
  (is (= #{} (:cells (eff "q-vol"))))
  (is (not (contains? (labels "q-vol") :write-cell)))
  (is (not (contains? (labels "q-vol") :read-cell)))
  (is (= "pure" (purity "q-vol")))
  (is (= #{} (:cells (eff "q-cellmap"))) "a map of cells only its keys read is its cells")
  (is (= "pure" (purity "q-cellmap"))))

(deftest multi-arity-rows-are-per-arity
  (is (= "pure" (an/eo-purity (:effect (an/eo-summary-arity sums "u3.eff/ma" 1)))))
  (is (= "impure" (an/eo-purity (:effect (an/eo-summary-arity sums "u3.eff/ma" 2))))))

;; ── the purity gate's answers. REWRITTEN 2026-12-11 (unit 3, step 2). The skeleton checked each row against
;; vs.macros/inferPurity first. That fn has no caller in src/ and does not run on wasm: a user program that calls it
;; traps on the shipped pair 53e611a8919c290b (`unreachable`; frames program/flen, leg:host.property-get,
;; vs.macros/-obj, readFusionFlags, purity-infer, inferPurity — docs/receipts/2026-12-11-type-system-u3 §9), so the
;; skeleton could not go green on any pair. The purity facts this tree runs on are F1's gate (analyzer.vs f1-purity:
;; a form in value position), and the effect rows replace that gate. So each row is first checked against f1-purity
;; itself: a row that stops being the gate's answer fails here, not silently. The rows are the skeleton's, less the
;; reduce row (the gate's answer for it is "unknown": it is a deliberate difference, below) and with a mapv row.
(defn- rd-form [s] (vs.reader/read-string s nil))
(defn- gate [f] (an/f1-purity f (an/f1-locals0) (sc/nsc-new nil)))

(def purity-table
  [["(+ 1 2)" "pure"]
   ["(conj [] 1)" "pure"]
   ["(str \"a\" 1)" "pure"]
   ["(let [x 1] (* x x))" "pure"]
   ["(mapv inc [1 2])" "pure"]
   ["(map inc [1 2])" "pure"]
   ["(fn [x] (inc x))" "pure"]
   ["(quote (println 1))" "pure"]
   ["(swap! a inc)" "impure"]
   ["(println 1)" "impure"]
   ["(do (prn 1) 2)" "impure"]
   ["(throw (ex-info \"x\" {}))" "impure"]
   ["(map println [1 2])" "impure"]
   ["(rand)" "impure"]
   ["(fn [x] (println x))" "impure"]
   ["(if (pos? 1) :a (vswap! v inc))" "impure"]
   ["(deref a)" "unknown"]
   ["(foo 1)" "unknown"]
   ["(fn [g] (g 1))" "unknown"]])

(deftest the-gates-answers-are-reproduced
  (doseq [[s want] purity-table]
    (let [f (rd-form s)]
      (testing s
        (is (= want (gate f)) "the row is f1-purity's own answer")
        (is (= want (an/eo-purity-of-form f)))))))

;; the two places the row answers otherwise, on purpose (U3 §2.1). The gate judges every argument of a fn-calling
;; core fn as a fn it calls, so a reduce over data reads unknown on its init and its collection (F1's own note above
;; f1-tl-coll-purity); the row reads the data as data. And a cell the frame owns is masked.
(deftest the-deliberate-differences
  (let [f (rd-form "(reduce + 0 (range 10))")]
    (is (= "unknown" (gate f)) "the gate reads 0 and (range 10) as fns reduce calls")
    (is (= "pure" (an/eo-purity-of-form f))))
  (let [f (rd-form "(let [v (volatile! 0)] (vswap! v inc) @v)")]
    (is (= "impure" (gate f)))
    (is (= "pure" (an/eo-purity-of-form f)))))

;; ── the record lines (U3 §2.5)
(deftest summary-lines-round-trip
  (doseq [nm ["inc1" "add" "printer" "rd" "emit!" "note!" "hof" "app" "q-vol"]]
    (let [s (an/eo-summary sums (str "u3.eff/" nm))
          ls (an/eo-lines s)]
      (testing nm
        (is (= 2 (count ls)))
        (is (str/starts-with? (first ls) "effect "))
        (is (str/starts-with? (second ls) "own "))
        (is (= (select-keys s [:effect :own]) (an/eo-parse-lines ls)))))))

(deftest the-line-text-is-fixed
  (is (= ["effect 2 alloc,write-cell w:p0.code" "own 2 b,s -> alias:0.code.@"]
         (an/eo-lines (an/eo-summary sums "u3.eff/emit!"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary sums "u3.eff/inc1"))) "no label is written -")
  (is (= ["effect 2 alloc latent=0" "own 2 b,b -> fresh"] (an/eo-lines (an/eo-summary sums "u3.eff/hof"))))
  ;; x is stored into an atom: shared; the answer is the atom's new version, which the atom keeps: shared
  (is (= ["effect 1 alloc,write-cell w:g:u3.eff/log" "own 1 s -> shared"]
         (an/eo-lines (an/eo-summary sums "u3.eff/note!")))))

;; the intrinsic roster (spec §3 step 2): a kernel leaf a compiler file calls by name has no definition to read, so its
;; row is declared by hand (analyzer.vs eo-intrinsic-class; the basis of each is its intern.vs row or the kernel body
;; its ground row binds). A form's count and its type tests read their argument and answer a scalar; form-nth answers
;; an element of its argument; the macro expander's qualified spellings (vs.form-runtime/formCount, formNth) are the
;; same bodies. The builders: reader-accum-new answers a new builder, reader-accum-push is conj! (the handle updated,
;; the element stored in it), make-list seals its argument as persistent! does, and a symbol's name is a new string.
(def leaf-sums
  (an/eo-infer-source
   (str "(ns u3.leaf)\n"
        "(defn n-of [f] (form-count f))\n"
        "(defn head [f] (form-nth f 0))\n"
        "(defn sym-len [x] (if (reader-symbol? x) (string-length x) 0))\n"
        "(defn q-of [f] (vs.form-runtime/formCount f))\n"
        "(defn q-at [f i] (vs.form-runtime/formNth f i))\n"
        "(defn len [a] (js-length a))\n"
        "(defn at [a i] (js-nth a i))\n"
        "(defn nm-of [s] (reader-symbol-name s))\n"
        "(defn mk [n] (vs.reader-host/sym n nil))\n"
        "(defn acc0 [] (vs.analyzer/reader-accum-new))\n"
        "(defn push [a x] (vs.analyzer/reader-accum-push a x))\n"
        "(defn seal [a] (vs.analyzer/make-list a))\n"
        "(defn pair [x y]\n"
        "  (vs.analyzer/make-list\n"
        "    (vs.analyzer/reader-accum-push (vs.analyzer/reader-accum-push (vs.analyzer/reader-accum-new) x) y)))\n"
        "(defn counts [fs] (mapv vs.form-runtime/formCount fs))\n"
        ;; core.vs's kernel rows, by the qualified spelling another file calls them by
        "(defn nil0 [] (vs.core/rt-nil))\n"
        "(defn nilq [x] (vs.core/rt-nil? x))\n"
        "(defn sum2 [a b] (vs.core/num-add a b))\n"
        "(defn sat [v i] (vs.core/rt-seqat v 1 i))\n"
        "(defn put [m k v] (vs.core/rt-passoc m k v))\n"
        "(defn cat2 [a b] (vs.core/rt-scat a b))\n"
        "(defn call1 [f a] (vs.core/rt-call1 f a))\n"
        "(defn lt [a b] (vs.core/num-lt a b))\n"
        "(defn av [b] (vs.core/rt-accvec b))\n"
        "(defn sym2 [n m] (vs.core/rt-mksym2 n m))\n"
        "(defn c0 [f] (vs.core/rt-call0 f))\n"
        "(defn sc [a b] (vs.core/__vs-strConcat a b))\n"
        "(defn from [c i] (vs.core/rt-seq-from c 1 i))\n"
        "(defn atm [v] (vs.core/rt-atom-new v))\n"
        "(defn addp [a b] (vs.core/num-addp a b))\n"
        "(defn tail [c] (vs.core/rt-cell-rest c))\n"
        "(defn lx [it] (vs.core/rt-lix it))\n"
        "(defn ty [x] (vs.core/js-typeof x))\n"
        "(defn pk [a] (vs.core/rt-atom-peek a))\n"
        "(defn quo [a b] (vs.core/num-div a b))\n"
        "(defn same [a b] (vs.core/rt-ident? a b))\n"
        "(defn al [b] (vs.core/rt-acclist b))\n"
        "(defn cutr [s a j] (vs.core/rt-ssub-r s a j))\n"
        "(defn setf [s i v] (vs.core/rt-struct-set-mut s i v))\n"
        "(defn aset1 [b i x] (vs.core/rt-acc-set b i x))\n"
        "(defn ctor [a b] (let [s (vs.core/rt-struct-alloc-t 7 0 0 0)] (vs.core/rt-struct-set-mut s 0 a) (vs.core/rt-struct-set-mut s 1 b) s))\n"
        "(defn el [a i] (vs.core/aget a i))\n"
        "(defn ent [k v] (vs.core/rt-map-entry k v))\n"
        "(defn vol [v] (vs.core/rt-volatile-new v))\n"
        "(defn smap [] (vs.core/rt-sorted-map0))\n"
        "(defn tb [x] (type-byte x))\n"
        "(defn fso [fr i] (frame-slot-offset fr i))\n"
        "(defn fss [fr i v] (frame-set-slot-offset fr i v))\n"
        "(defn fmk [a] (let [b (frame-create 1 2)] (frame-set-slot-offset b 0 a) b))\n"
        "(defn rfi [x] (ref-instance? x))\n"
        "(defn pcnt [f] (polymorphic-count f))\n"
        "(defn eofq [x] (eof-sentinel? x))\n"
        "(defn sc3 [a b c] (string-concat-3 a b c))\n"
        "(defn ngt [a b] (vs.core/num-gt a b))\n"
        "(defn ma [m k v] (vs.core/rt-map-assoc m k v))\n"
        "(defn sts [s i v] (vs.core/rt-stream-set! s i v))\n"
        "(defn aw [a v] (vs.core/rt-atom-write! a v))\n"
        "(defn vn3 [v i d] (vs.core/vector-nth-arm v i d))\n"
        "(defn dr [a] (js/kr.runtime_deref a))\n"
        "(defn sp [r p c] (vs.core/rt-strput r p c))\n"
        "(defn ks [m] (vs.core/__vs-hmKeysArm m))\n"
        "(defn rth [e] (vs.core/rt-rethrow e))\n"
        "(defn ag [a i] (aget a i))\n"
        "(defn isa [x] (js/Array.isArray x))\n"
        "(defn kw [n s] (vs.reader-host/keyword n s))\n"
        "(defn chm [m k] (vs.core/rt-coll-map-has? m k))\n"
        "(defn chm0 [m k] (contains? m k))\n"
        "(defn cmd [m k] (vs.core/rt-coll-map-dissoc m k))\n"
        "(defn cmd0 [m k] (dissoc m k))\n"
        "(defn nt [] (vs.core/rt-nano-time))\n"
        "(defn nt0 [] (rand))\n"
        "(defn cn [f o] (vs.core/rt-calln f o))\n"
        "(defn cn0 [f o] (apply f o))\n"
        "(defn sh [s] (vs.core/rt-str-hash32 s))\n"
        "(defn sh0 [s] (hash s))\n"
        "(defn mv [m] (vs.core/rt-map-vals m))\n"
        "(defn mv0 [m] (vals m))\n"
        "(defn ta [t k v] (vs.core/rt-transient-assoc t k v))\n"
        "(defn ta0 [t k v] (assoc! t k v))\n"
        "(defn kws [k] (vs.core/rt-kw-str k))\n"
        "(defn kws0 [k] (name k))\n"
        "(defn hv [m] (vs.core/__vs-hmValsArm m))\n"
        "(defn hv0 [m] (vals m))\n"
        "(defn vn [v i] (vs.core/vector-nth2 v i))\n"
        "(defn vn0 [v i] (nth v i))\n"
        "(defn ti [] (vs.core/rt-thread-id))\n"
        "(defn ti0 [] (rand))\n"
        "(defn hmc [m] (vs.core/hash-map-count m))\n"
        "(defn hmc0 [m] (count m))\n"
        "(defn nq [a b] (vs.core/num-quot a b))\n"
        "(defn nq0 [a b] (quot a b))\n"
        "(defn kwo [s] (vs.core/rt-kw-of s))\n"
        "(defn kwo0 [s] (keyword s))\n"
        "(defn nr [] (vs.core/num-rand))\n"
        "(defn nr0 [] (rand))\n"
        "(defn gd [m k d] (vs.core/rt-get-door m k d))\n"
        "(defn gd0 [m k d] (get m k d))\n"
        "(defn nrm [a b] (vs.core/num-rem a b))\n"
        "(defn nrm0 [a b] (rem a b))\n"
        "(defn zm [ks xs] (vs.core/rt-zipmap ks xs))\n"
        "(defn zm0 [ks xs] (zipmap ks xs))\n"
        "(defn td [t k] (vs.core/rt-transient-dissoc t k))\n"
        "(defn td0 [t k] (dissoc! t k))\n"
        "(defn cmp [a b] (vs.core/rt-compare a b))\n"
        "(defn cmp0 [a b] (compare a b))\n"
        "(defn sg [s k d] (vs.core/__vs-setGetArm s k d))\n"
        "(defn sg0 [s k d] (get s k d))\n"
        "(defn fc [x] (vs.core/rt-fobj-cst x))\n"
        "(defn fc0 [x] (constantly x))\n"
        "(defn np [x] (vs.core/num-pos? x))\n"
        "(defn np0 [x] (pos? x))\n"
        "(defn nmd [a b] (vs.core/num-mod a b))\n"
        "(defn nmd0 [a b] (mod a b))\n"
        "(defn pl [s] (vs.core/rt-pint s))\n"
        "(defn pl0 [s] (parse-long s))\n"
        "(defn kt [k] (vs.core/rt-kw-text k))\n"
        "(defn kt0 [k] (keyword k))\n"
        ;; reader.vs's cursor leaves: the cursor is a cell its leaves read and move in place
        "(defn pos-of [r] (vs.reader/cursor-pos r))\n"
        "(defn step [r] (vs.reader/cursor-advance-byte r))\n"
        "(defn ch [r] (vs.reader/cursor-advance r))\n"
        "(defn cut [r a b] (vs.reader/cursor-slice r a b))\n"
        "(defn bad [r m] (vs.reader/reader-error! r m))\n"
        "(defn first-byte [s] (let [r (vs.reader/make-reader s nil)] (vs.reader/cursor-peek-byte r)))\n")))

(deftest the-intrinsic-roster
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/n-of"))))
  (is (= ["effect 1 -" "own 1 b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/head"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sym-len"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/q-of"))))
  (is (= ["effect 2 -" "own 2 b,b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/q-at"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/len"))))
  (is (= ["effect 2 -" "own 2 b,b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/at"))))
  (is (= ["effect 1 alloc" "own 1 b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nm-of"))))
  (is (= ["effect 1 alloc" "own 1 b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/mk"))))
  (is (= ["effect 0 alloc" "own 0 - -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/acc0"))))
  (is (= ["effect 2 alloc" "own 2 c,c -> reuse:0"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/push"))))
  (is (= ["effect 1 alloc" "own 1 c -> reuse:0"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/seal"))))
  ;; the analyzer's own idiom: a builder the frame made, pushed and sealed, is a new form that holds x and y
  (is (= ["effect 2 alloc" "own 2 c,c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/pair"))))
  ;; a rostered leaf handed to mapv as a fn value is read by its row: each form is read, the counts are a new vector
  (is (= ["effect 1 alloc" "own 1 b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/counts"))))
  ;; core.vs's kernel rows: a constant and a test are scalars, a number is a scalar (its box is not counted), an item is
  ;; a part of the sequential, assoc is an update of the map, a concatenation is a new string, and a call of the fn
  ;; argument puts it in :latent (`apply`'s reading) instead of `any`
  (is (= ["effect 0 -" "own 0 - -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nil0"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nilq"))))
  (is (= ["effect 2 -" "own 2 b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sum2"))))
  (is (= ["effect 2 -" "own 2 b,b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sat"))))
  (is (= ["effect 3 alloc" "own 3 c,c,c -> reuse:0"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/put"))))
  (is (= ["effect 2 alloc" "own 2 b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cat2"))))
  (is (= #{0} (:latent (:effect (an/eo-summary-arity leaf-sums "u3.leaf/call1" 2)))))
  (is (not (contains? (:labels (:effect (an/eo-summary-arity leaf-sums "u3.leaf/call1" 2))) :any)))
  ;; the second batch: a comparison is a scalar, a builder's items copied into a new vector hold the builder, a symbol's
  ;; marker is a new string, and a call of a fn with no argument is that fn's row
  (is (= ["effect 2 -" "own 2 b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/lt"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/av"))))
  (is (= ["effect 2 alloc" "own 2 b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sym2"))))
  (is (= #{0} (:latent (:effect (an/eo-summary-arity leaf-sums "u3.leaf/c0" 1)))))
  ;; the third batch: the bridge's concatenation is a new string, a seq from an index holds what it views (as `drop`
  ;; does), and a new atom holds its value (as `atom` does)
  (is (= ["effect 2 alloc" "own 2 b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sc"))))
  (is (= ["effect 2 alloc" "own 2 c,c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/from"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/atm"))))
  ;; the fourth batch: a sum, a cons cell's rest (a part of it), a list's items in a new builder (as `seq` holds
  ;; them), a type name (a new string), and an atom's value read (the cell read, its content out, as `deref`)
  (is (= ["effect 2 -" "own 2 b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/addp"))))
  (is (= ["effect 1 -" "own 1 b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/tail"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/lx"))))
  (is (= ["effect 1 alloc" "own 1 b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ty"))))
  (is (= ["effect 1 read-cell r:p0" "own 1 b -> alias:0.@"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/pk"))))
  ;; the fifth batch: a quotient (by zero is partiality, not :throw, §2.1), an identity test, a builder's items as a
  ;; new list (which holds them), and a substring from the right (a new string)
  (is (= ["effect 2 -" "own 2 b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/quo"))))
  (is (= ["effect 2 -" "own 2 b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/same"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/al"))))
  (is (= ["effect 3 alloc" "own 3 b,b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cutr"))))
  ;; the sixth batch: a struct's field set on a struct the caller holds is a write through the first parameter, the
  ;; value stored there shared, the struct answered; a builder's slot set the same, the value answered; and a
  ;; generated constructor's shape, which writes only the block it built and answers it: an allocation, fields consumed
  (is (= ["effect 3 write-cell w:p0" "own 3 c,b,s -> alias:0"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/setf"))))
  (is (= ["effect 3 write-cell w:p0" "own 3 b,b,s -> alias:2"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/aset1"))))
  (is (= ["effect 2 alloc" "own 2 c,c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ctor"))))
  ;; the seventh batch: an element (a part, nil past the end), a map entry and a volatile (new blocks that hold their
  ;; arguments, as `vector` and `volatile!`), an empty sorted map (a new block), and the bare intern-table leaf
  ;; type-byte (a scalar)
  (is (= ["effect 2 -" "own 2 b,b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/el"))))
  (is (= ["effect 2 alloc" "own 2 c,c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ent"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/vol"))))
  (is (= ["effect 0 alloc" "own 0 - -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/smap"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/tb"))))
  ;; the eighth batch, the slab frame family: a slot is a cell (a lazy seq's thunk slot is overwritten in place), so a
  ;; slot read through a parameter is a cell read and a slot write a cell write; a frame the leaf builds, writes and
  ;; answers reads as the constructor above does
  (is (= ["effect 2 read-cell r:p0" "own 2 b,b -> alias:0.@"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/fso"))))
  (is (= ["effect 3 write-cell w:p0" "own 3 c,b,s -> alias:0"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/fss"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/fmk"))))
  ;; the ninth batch: bare intern-table leaves and heap-class tests, each a scalar of its argument, and a string
  ;; concatenation, a new string of its operands' bytes
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/rfi"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/pcnt"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/eofq"))))
  (is (= ["effect 3 alloc" "own 3 b,b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sc3"))))
  ;; the tenth batch: vs.core leaves classed as the core fn of the same shape — a compare, an assoc (as rt-passoc), a
  ;; slot write answering the value (as rt-acc-set), an atom's cell written, and an element read with a default, which
  ;; joins the default into the answer as get's does (the default is consumed, `c`: a parameter the answer may be
  ;; whole is, as `ident`'s in u3_ownership_test.vs)
  (is (= ["effect 2 -" "own 2 b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ngt"))))
  (is (= ["effect 3 alloc" "own 3 c,c,c -> reuse:0"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ma"))))
  (is (= ["effect 3 write-cell w:p0" "own 3 b,b,s -> alias:2"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sts"))))
  (is (= ["effect 2 write-cell w:p0" "own 2 b,s -> alias:0.@"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/aw"))))
  (is (= ["effect 3 -" "own 3 b,b,c -> shared"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/vn3"))))
  ;; the eleventh batch: a js/ head a ground row binds reads its row (an atom's deref, as rt-atom-peek), a buffer
  ;; written in place with a count out, a map's keys (a new seq, as rt-lix), and a leaf that throws its argument
  (is (= ["effect 1 read-cell r:p0" "own 1 b -> alias:0.@"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/dr"))))
  (is (= ["effect 3 write-cell w:p0" "own 3 b,b,b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sp"))))
  (is (= ["effect 1 alloc" "own 1 c -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ks"))))
  (is (= "effect 1 throw" (first (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/rth")))))
  (is (= [:shared] (:params (:own (an/eo-summary leaf-sums "u3.leaf/rth")))))
  ;; the twelfth batch: a bare aget outside vs.core, a js/ head a ground row binds, a keyword built from its arguments
  (is (= ["effect 2 -" "own 2 b,b -> alias:0.*"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ag"))))
  (is (= ["effect 1 -" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/isa"))))
  (is (= ["effect 2 alloc" "own 2 b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kw"))))
  ;; the thirteenth batch: each leaf reads as the core fn named — contains?, dissoc, rand, apply
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/chm0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/chm"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cmd0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cmd"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nt0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nt"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cn0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cn"))))
  ;; the fourteenth batch: hash, vals, assoc!
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sh0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sh"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/mv0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/mv"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ta0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ta"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kws0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kws"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/hv0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/hv"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/vn0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/vn"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ti0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ti"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/hmc0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/hmc"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nq0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nq"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kwo0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kwo"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nr0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nr"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/gd0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/gd"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nrm0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nrm"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/zm0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/zm"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/td0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/td"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cmp0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cmp"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sg0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/sg"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/fc0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/fc"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/np0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/np"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nmd0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/nmd"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/pl0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/pl"))))
  (is (= (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kt0")) (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/kt"))))
  ;; reader.vs's cursor: a read and a move of the cell the parameter is (the parameter stays borrowed), a new
  ;; string, a thrown error that keeps the message, and a reader the frame made, whose moves stay in the frame
  (is (= ["effect 1 read-cell r:p0" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/pos-of"))))
  (is (= ["effect 1 write-cell w:p0" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/step"))))
  (is (= ["effect 1 alloc,write-cell w:p0" "own 1 b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/ch"))))
  (is (= ["effect 3 alloc" "own 3 b,b,b -> fresh"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/cut"))))
  (is (= "effect 2 alloc,read-cell,throw r:p0" (first (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/bad")))))
  (is (= [:borrowed :shared] (:params (:own (an/eo-summary leaf-sums "u3.leaf/bad")))))
  (is (= ["effect 1 alloc" "own 1 b -> scalar"] (an/eo-lines (an/eo-summary leaf-sums "u3.leaf/first-byte")))))

;; the bare spelling, as the compiler's own files write it: the kernel binds a builder per namespace, so a bare
;; make-vector in vs.analyzer is vs.analyzer/make-vector, and in a namespace the kernel binds nothing for it is an
;; unknown callee. eo-infer-source analyzes each form, and the analyzer resolves no bare builder in a scope handed to it
;; by name, so the definitions are noted as vs-def-core's call will note them: from their source, in their namespace.
;; The two names are this test's own, and the table is put back as it was.
(deftest a-bare-leaf-reads-its-namespaces-row
  (let [rd (fn [s] (vs.reader/read-string s nil))
        saved (deref an/eo-table)
        q (an/eo-note-top!
           (rd "(defn eo--t-pair [x y] (make-vector (reader-accum-push (reader-accum-push (reader-accum-new) x) y)))")
           (sc/nsc-new "vs.analyzer"))
        o (an/eo-note-top! (rd "(defn eo--t-pair [a] (make-vector a))") (sc/nsc-new "u3.elsewhere"))
        mine (an/eo-summary-of q 2)
        other (an/eo-summary-of o 1)]
    (reset! an/eo-table saved)
    (is (= "vs.analyzer/eo--t-pair" q))
    (is (= ["effect 2 alloc" "own 2 c,c -> fresh"] (an/eo-lines mine)))
    ;; NEGATIVE
    (is (= "u3.elsewhere/eo--t-pair" o))
    (is (contains? (:labels (:effect other)) :any) "no row for u3.elsewhere/make-vector")
    (is (= [:shared] (:params (:own other))))))

;; core.vs writes its kernel rows bare: in vs.core a bare rt-passoc is vs.core/rt-passoc, an update of the map that stores
;; the key and the value; the same bare name in another namespace is an unknown callee. Noted as the test above notes.
(deftest a-bare-core-leaf-reads-vs-cores-row
  (let [rd (fn [s] (vs.reader/read-string s nil))
        saved (deref an/eo-table)
        q (an/eo-note-top! (rd "(defn eo--t-put [m k v] (rt-passoc m k v))") (sc/nsc-new "vs.core"))
        o (an/eo-note-top! (rd "(defn eo--t-put [m k v] (rt-passoc m k v))") (sc/nsc-new "u3.elsewhere"))
        mine (an/eo-summary-of q 3)
        other (an/eo-summary-of o 3)
        ;; a bare leaf is read by the spelling its row has: eo-hof-fn-at? and class 2's join of a default name
        ;; vs.core/rt-fobj-cst and vs.core/rt-get-door, and core.vs calls them bare (receipt §37)
        qc (an/eo-note-top! (rd "(defn eo--t-cst [x] (rt-fobj-cst x))") (sc/nsc-new "vs.core"))
        qd (an/eo-note-top! (rd "(defn eo--t-door [m k d] (rt-get-door m k d))") (sc/nsc-new "vs.core"))
        cst (an/eo-summary-of qc 1)
        door (an/eo-summary-of qd 3)]
    (reset! an/eo-table saved)
    (is (= "vs.core/eo--t-put" q))
    (is (= ["effect 3 alloc" "own 3 c,c,c -> reuse:0"] (an/eo-lines mine)))
    (is (= ["effect 1 alloc" "own 1 s -> fresh"] (an/eo-lines cst)))
    (is (= ["effect 3 -" "own 3 b,b,c -> shared"] (an/eo-lines door)))
    ;; NEGATIVE
    (is (contains? (:labels (:effect other)) :any) "no row for u3.elsewhere/rt-passoc")))

;; ── step 4: F1 reads the projection. f1-qverdict answers eo-qverdict for a name F1 never noted (a corpus namespace's
;; def, where auto-walk-eligible? does not run): the summary this compile noted, projected; a ^:pure / ^:impure mark is
;; trusted (§7 Q4); a var a binding may rebind, a cell, a value or a name with no summary is "unknown"
(deftest f1-reads-the-projection
  (let [saved @an/eo-table]
    (reset! an/eo-table nil)
    (an/eo-source-run! (str src
                            "(defn ^:pure mp [x] (println x))\n"
                            "(defn ^:impure mi [x] x)\n"
                            "(defn mf {:pure true} [x] (println x))\n"))
    (is (= "pure" (an/eo-qverdict "u3.eff/inc1")))
    (is (= "pure" (an/eo-qverdict "u3.eff/twice")) "a pure user callee keeps its caller pure")
    (is (= "impure" (an/eo-qverdict "u3.eff/printer")))
    (is (= "impure" (an/eo-qverdict "u3.eff/ma")) "one impure arity makes the name impure")
    (is (= "pure" (an/eo-qverdict "u3.eff/mp")) "a ^:pure mark is trusted over the row")
    (is (= "pure" (an/eo-qverdict "u3.eff/mf")) "and in the attr map")
    (is (= "impure" (an/eo-qverdict "u3.eff/mi")) "a ^:impure mark wins")
    ;; NEGATIVE
    (is (= "unknown" (an/eo-qverdict "u3.eff/hof")) "it calls its parameter")
    (is (= "unknown" (an/eo-qverdict "u3.eff/rd")) "a cell it does not own")
    (is (= "unknown" (an/eo-qverdict "u3.eff/soft")) "a ^:redef var")
    (is (= "unknown" (an/eo-qverdict "u3.eff/log")) "a cell, not a fn")
    (is (= "unknown" (an/eo-qverdict "u3.eff/no-such")) "no summary")
    (reset! an/eo-table saved)))
