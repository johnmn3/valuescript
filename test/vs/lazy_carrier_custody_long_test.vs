;; lazy_carrier_custody_long_test.vs — c-speed U2.1, K1's guard item `lazy-carrier-custody-long` (the brief
;; docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §3 K1 "The guard"; vs/bench/runs-2026-11-06/u2/k1-guard.sh
;; runs it). RUNS ON U2.1's PROBE PAIR, 3 OF 3: K1 moves acc_append's store rule ahead of its slot write, the same tally
;; texts the 2026-10-28 lazy-carrier custody fix guards, and that defect's death point "wandered run to run" — one passing
;; run proves nothing, so the guard runs this file three times and all three must agree. On the shipped pair
;; (3261508d85821993, which carries the 2026-10-28 custody fix and not K1): 38 passed, 0 failed, one run, 2026-11-06 9:05 PM
;; ET (the file's compile and run, 16 s).
;;
;; THE SHAPE (vs/src/vs/kernel/wasm/tally.vs tally_store, the WIDENED arm's comment): "the kernel rebuild dies at eval_ir —
;; emit:fn's dedup loop lazily realizes collect-locals (~10,250 visits, 669 locals) and partway through, a force-store into
;; an uncounted, unlogged LZSQ carrier (program_runtime.vs cv_lzhead) stored a realized value no arm held; the next
;; realization step read it freed". Here: vs/src/vs/wasm/transpile.vs's own collect-locals (:4540, the arms this body
;; uses, verbatim) and its emit :fn dedup loop (:3819-3830) over a synthetic fn body of 669 lets — 10,259 node visits
;; (`visits`, below), 752 let-introduced locals of which 669 are distinct (every 8th let re-declares an earlier local at its
;; own type, which the dedup skips). The lazy walk is made OUTSIDE a unit and realized INSIDE one — vs.core/
;; prog-h-future-spawn, the serial future, which runs its thunk as a unit (rt-unit-begin … rt-unit-end-hold: a tally scope
;; whose toss frees what it allocated and no holder took) — so every realization step stores a value the unit allocated
;; into a carrier made before it; then every realized value is read back AFTER the unit's toss and after churn (a freed block
;; handed out again would read as something else), against the eager walk (the comment's eager-realization A/B).
;; WHAT A PROGRAM CANNOT CHOOSE: which arm of tally_store each force-store takes. A carrier made in a form's (or a fn
;; body's) scope is noted by that scope's open log (the K6 arm); the eval_ir carrier was uncounted and unlogged because the
;; frames that made it opened no scope (program_runtime.vs leg:r.hs's note: "a frame WITHOUT the close … keeps r.h / r.l,
;; region-only"), which no program frame is. No row reports the arm (vs.memstat/tally's counters are aggregates). So the
;; file pins the outcome the custody rule exists for, under whatever arm the pair's stores take: three shapes — a carrier a
;; deftest's let makes, one a top-level def holds and a later top-level form realizes, and one captured only by the unit's
;; closure — each realized inside a unit, each read back whole after it.
(ns lazy-carrier-custody-long-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── the synthetic fn body, in transpile.vs's IR node shape ──
(defn- local-of [i] {:name (str "loc" i) :type (if (zero? (rem i 3)) :i64 :i32)})
(defn- lg [i] {:op :local-get :index i})
;; fourteen visited nodes: an if over a cmp, a binop chain, a do of a drop and two reads
(defn- stmt [i]
  {:op :if
   :cond {:op :cmp :lhs (lg i) :rhs (lg (+ i 1))}
   :then {:op :binop :lhs (lg i) :rhs {:op :binop :lhs (lg (+ i 2)) :rhs (lg (+ i 3))}}
   :else {:op :do :exprs [{:op :drop :arg (lg i)} (lg (+ i 1)) (lg (+ i 2))]}})
(defn- let-of [i]
  {:op :let
   :decls (if (if (pos? i) (zero? (rem i 8)) false)
            [[(local-of i) {:op :const :value i}] [(local-of (quot i 2)) {:op :const :value 0}]]   ;; an earlier local again
            [[(local-of i) {:op :const :value i}]])
   :body (if (zero? (rem i 3)) {:op :drop :arg (stmt i)} (stmt i))})
(defn- body-of [n] {:op :do :exprs (mapv let-of (range n))})

;; ── transpile.vs collect-locals (:4540), the arms this body reaches, verbatim: a lazy concat / mapcat walk ──
(defn- collect-locals [node]
  (case (:op node)
    :let   (concat (map first (:decls node))
                   (collect-locals (:body node)))
    :do    (mapcat collect-locals (:exprs node))
    :if    (concat (collect-locals (:cond node))
                   (collect-locals (:then node))
                   (collect-locals (:else node)))
    :binop (concat (collect-locals (:lhs node))
                   (collect-locals (:rhs node)))
    :cmp   (concat (collect-locals (:lhs node))
                   (collect-locals (:rhs node)))
    :drop  (collect-locals (:arg node))
    nil))

;; the visits that walk makes, counted eagerly; and the eager walk itself (the A/B's eager arm)
(defn- visits [node]
  (+ 1 (case (:op node)
         :let (visits (:body node))
         :do (reduce + 0 (map visits (:exprs node)))
         :if (+ (visits (:cond node)) (visits (:then node)) (visits (:else node)))
         :binop (+ (visits (:lhs node)) (visits (:rhs node)))
         :cmp (+ (visits (:lhs node)) (visits (:rhs node)))
         :drop (visits (:arg node))
         0)))
(defn- walk-eager [acc node]
  (case (:op node)
    :let (walk-eager (reduce conj acc (mapv first (:decls node))) (:body node))
    :do (reduce walk-eager acc (:exprs node))
    :if (walk-eager (walk-eager (walk-eager acc (:cond node)) (:then node)) (:else node))
    :binop (walk-eager (walk-eager acc (:lhs node)) (:rhs node))
    :cmp (walk-eager (walk-eager acc (:lhs node)) (:rhs node))
    :drop (walk-eager acc (:arg node))
    acc))

;; ── transpile.vs emit :fn's dedup loop (:3820-3830): the first declaration of a name wins; a re-declaration at another
;; type is a source error ──
(defn- dedup [all-locals]
  (loop [seen {} out [] rest all-locals]
    (if (empty? rest)
      out
      (let [l (first rest) nm (:name l) ty (:type l) prior-ty (get seen nm)]
        (cond
          (nil? prior-ty) (recur (assoc seen nm ty) (conj out l) (next rest))
          (= prior-ty ty) (recur seen out (next rest))
          :else (throw (ex-info "local redeclared with a different type" {:name nm})))))))

(defn- in-a-unit [thunk] (vs.core/prog-h-future-spawn thunk))

(def body (body-of 669))
(def eager (walk-eager [] body))

(deftest the-shape-is-eval-irs
  (is (= 10259 (visits body)) "collect-locals' visits (the comment's ~10,250)")
  (is (= 752 (count eager)) "let-introduced locals, re-declarations included")
  (is (= 669 (count (dedup eager))) "distinct locals (the comment's 669)"))

(deftest a-lets-carrier-realized-in-a-unit-read-back-after
  (dotimes [round 3]
    (let [all (collect-locals body)                              ;; the carrier: made here, unrealized
          locals (in-a-unit (fn [] (dedup all)))                ;; every step realized inside the unit
          churn (count (vec (map (fn [i] (str "churn-" round "-" i)) (range 20000))))]
      (testing (str "round " round)
        (is (= 20000 churn))
        (is (= 669 (count locals)))
        (is (= (dedup eager) locals) "the unit's answer")
        (is (= 752 (count all)) "the carrier, read back after the unit")
        (is (= eager (vec all)) "every realized value, read back after the unit")
        (is (every? true? (map (fn [x y] (and (= (:name x) (:name y)) (= (:type x) (:type y)))) eager all)))
        (is (= locals (dedup all)) "the dedup again, over the realized carrier")))))

;; a carrier a top-level def holds, realized inside a unit by a LATER top-level form, read back by a third form and the
;; deftest after churn — the realization's values outlive both the unit and the form that ran it
(def all-top (collect-locals body))
(def locals-top (in-a-unit (fn [] (dedup all-top))))
(def churn-top (count (vec (map (fn [i] (str "churn-top-" i)) (range 40000)))))
(def read-top (vec all-top))

(deftest a-defs-carrier-realized-in-a-unit-read-back-after
  (is (= 40000 churn-top))
  (is (= (dedup eager) locals-top))
  (is (= eager read-top) "read back by the next form")
  (is (= eager (vec all-top)) "and again here")
  (is (= 669 (count (dedup all-top)))))

;; a carrier only the unit's closure names: made by the thunk's caller and handed in by capture, realized and dropped
;; inside the unit, its locals (the unit's answer) read after it
(deftest a-captured-carrier-realized-in-a-unit
  (dotimes [round 3]
    (let [locals (let [all (collect-locals body)] (in-a-unit (fn [] (dedup all))))
          churn (count (vec (map (fn [i] (str "churn-c" round "-" i)) (range 20000))))]
      (is (= 20000 churn))
      (is (= (dedup eager) locals) (str "round " round))
      (is (= (mapv :name (dedup eager)) (mapv :name locals))))))
