;; vs-test-timeout: 120
;; gaps: TS-U3.1 TS-U3.2 TS-U3.8
(ns ts-u3-effect-rows-test
  "Unit 3 (docs/type-system/U3-effects-ownership.md §2.1, §2.5): every definition's effect row — its labels over
   alloc / read-cell / write-cell / throw / io / spawn / any, the cells it reaches through a parameter or a var, the
   parameters it calls — inferred from the source, masked for a cell its own frame owns, projected onto purity-infer's
   three answers, and written as two record lines that read back to the same summary. Red today: the U3 section of
   analyzer.vs (eo-infer-source, eo-summary, eo-purity, eo-purity-of-form, eo-lines, eo-parse-lines) does not exist;
   the only purity facts are vs.macros/purity-infer's head names and F1's per-compile verdicts."
  (:require [vs.analyzer :as an]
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

;; ── purity-infer's answers (vs.macros/inferPurity, macros.vs:8849): each row is first checked against inferPurity
;; itself, so a table row that stops being purity-infer's answer fails here, not silently
(defn- rd-form [s] (vs.reader/read-string s nil))

(def purity-table
  [["(+ 1 2)" "pure"]
   ["(conj [] 1)" "pure"]
   ["(str \"a\" 1)" "pure"]
   ["(let [x 1] (* x x))" "pure"]
   ["(reduce + 0 (range 10))" "pure"]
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
   ["(foo 1)" "unknown"]])

(deftest purity-infer-answers-are-reproduced
  (doseq [[s want] purity-table]
    (let [f (rd-form s)]
      (testing s
        (is (= want (vs.macros/inferPurity f nil)) "the row is purity-infer's own answer")
        (is (= want (an/eo-purity-of-form f)))))))

;; the two places the row answers otherwise, on purpose (U3 §2.1): a local call head may hold any fn (F1's own note,
;; analyzer.vs:6979-6983), and a cell the frame owns is masked
(deftest the-deliberate-differences
  (let [f (rd-form "(fn [g] (g 1))")]
    (is (= "pure" (vs.macros/inferPurity f nil)) "purity-infer takes a local head as pure")
    (is (= "unknown" (an/eo-purity-of-form f))))
  (let [f (rd-form "(let [v (volatile! 0)] (vswap! v inc) @v)")]
    (is (= "impure" (vs.macros/inferPurity f nil)))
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
