(ns var-block-atom-test
  "G1 Y7 (Act 1 D1-2 item 2, finishing the Var block after Y1's root) — THE VAR'S META AND FLAGS ARE EPHEMERAL ATOMS, AND
   A READ DEREFS: every write of a var's metadata (a def's meta, reset-meta!, alter-meta!, setMacro) and of its flags
   (MAYBE-FN, MAIN-BOUND, DYNAMIC — a ^:dynamic def and setDynamic —, LOCAL, WATCHED) is a swap / reset of an atom in the
   runtime atom domain; alter-meta! runs f INSIDE the swap (a lost swap re-runs f on the fresh map: no lost update);
   .alterRoot is the var's swap (Y1's); a read of a var keeps what it hands out in the reader's scope (kderef's protocol),
   so a value read and kept outlives the var's next root.
   (e) races only on the mesh, whose worker init replays a program's top-level forms, so its mesh leg is the replay-safe
   vs/wasm-threads/tests/progs/g1_y7_var_meta_contention_direct.vs (`vs mesh <it> --workers 2`:
   `meta-final= 4000 atom-final= 4000 expected= 4000`); on `vs test` the futures share one thread. vs-test-timeout: 300"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

;; ── (a) the meta writes: a def's meta, alter-meta! and reset-meta! answer the new map, and (meta v) reads it ─────────
(def ^{:k 1} m1 1)
(def m2 2)
(deftest a-meta-writes-answer-and-read-back
  (testing "a def's own metadata, and the {:ns :name} every var carries"
    (is (= 1 (:k (meta #'m1))))
    (is (= 'm1 (:name (meta #'m1))))
    (is (= 'm2 (:name (meta #'m2))) "a def with no metadata of its own takes {:ns :name} on its first read"))
  (testing "alter-meta! at each arity answers the new map, which (meta v) then reads"
    (is (= 2 (:k (alter-meta! #'m1 assoc :k 2))))
    (is (= 2 (:k (meta #'m1))))
    (is (= [3 4] ((juxt :a :b) (alter-meta! #'m1 assoc :a 3 :b 4))))
    (is (= [3 4] ((juxt :a :b) (meta #'m1)))))
  (testing "reset-meta! replaces the map and answers it"
    (is (= {:z 9} (reset-meta! #'m1 {:z 9})))
    (is (= {:z 9} (meta #'m1)))
    (is (= {:z 10} (alter-meta! #'m1 update :z inc)))
    (is (= {:z 11} (alter-meta! #'m1 update :z + 1)))
    (is (= {:z 14} (alter-meta! #'m1 update :z + 1 2)))
    (is (= {:z 14} (meta #'m1)))))

;; ── (b) alter-meta! runs f inside the swap ──────────────────────────────────────────────────────────────────────────────
(def mb 0)
(deftest b-f-sees-the-current-meta
  (testing "f is applied to the map it replaces, and that map is the var's meta while f runs"
    (reset-meta! #'mb {:n 1})
    (let [seen (atom nil)]
      (is (= {:n 2} (alter-meta! #'mb (fn [m] (reset! seen [m (meta #'mb)]) (update m :n inc)))))
      (is (= [{:n 1} {:n 1}] @seen))
      (is (= {:n 2} (meta #'mb))))))

(def ms 0)
(def ms-calls (atom 0))
(deftest b-a-lost-meta-swap-re-runs-f
  (testing "a write landing while f runs makes the swap lose: f runs again on the fresh map, and neither write is lost"
    (reset-meta! #'ms {})
    (let [res (alter-meta! #'ms (fn [m]
                                  (when (= 1 (swap! ms-calls inc))
                                    (alter-meta! #'ms assoc :inner 10))   ;; the competing write, while the outer f runs
                                  (assoc m :outer 1)))]
      (is (= 2 @ms-calls) "f ran twice: the first swap lost to the nested write")
      (is (= {:inner 10 :outer 1} res))
      (is (= {:inner 10 :outer 1} (meta #'ms)) "the nested write and the outer write both stand"))))

;; ── (c) the flags: each bit a reader asks still reads as its writer set it ─────────────────────────────────────────────
(def ^:dynamic *dv* 1)
(def ndv 1)
(def sdv 1)
(defn mf [] :mf)
(def wv 1)
(def wv-seen (atom []))
(deftest c-flags-read-as-written
  (testing "DYNAMIC from a ^:dynamic def: binding takes the var"
    (is (= [2 1] [(binding [*dv* 2] *dv*) *dv*]))
    (is (true? (.isDynamic #'*dv*))))
  (testing "a user var no ^:dynamic def made refuses binding: Clojure's IllegalStateException"
    (is (false? (.isDynamic #'ndv)))
    (is (= "Can't dynamically bind non-dynamic var: var-block-atom-test/ndv"
           (try (binding [ndv 2] ndv) (catch IllegalStateException e (ex-message e))))))
  (testing "setDynamic sets DYNAMIC and clears it"
    (.setDynamic #'sdv)
    (is (true? (.isDynamic #'sdv)))
    (is (= 2 (binding [sdv 2] sdv)))
    (.setDynamic #'sdv false)
    (is (false? (.isDynamic #'sdv))))
  (testing "MAYBE-FN, a defn's var: it derefs to the fn and calls as it"
    (is (= :mf (#'mf)))
    (is (fn? @#'mf)))
  (testing "WATCHED: a watched var's watch sees alter-var-root"
    (add-watch #'wv :k (fn [k r o n] (swap! wv-seen conj [k o n])))
    (alter-var-root #'wv inc)
    (is (= [[:k 1 2]] @wv-seen))
    (remove-watch #'wv :k))
  (testing "LOCAL: with-local-vars' unnamed var"
    (is (= "#<Var: --unnamed-->" (with-local-vars [x 1] (str x))))
    (is (= 2 (with-local-vars [x 1] (var-set x 2) @x))))
  (testing "MAIN-BOUND, a core dynamic var: dynamic, and binding takes it"
    (is (true? (.isDynamic #'*out*)))
    (is (= "[1 2 ...]" (binding [*print-length* 2] (pr-str [1 2 3]))))))

;; ── (d) a read derefs the var's atom; what it hands out is the reader's (the scope keeps it) ───────────────────────────
;; (the roots change by alter-var-root: a def nested in a deftest body runs at load, before the forms ahead of it)
(def rd 1)
(def rd 2)
(defn read-rd [] rd)
(def kv [1 2 3])
(deftest d-reads-deref-the-var-atom
  (testing "every read path answers the root after a redefinition"
    (is (= [2 2 2 2] [rd (read-rd) @#'rd (var-get #'rd)]))
    (alter-var-root #'rd inc)
    (is (= [3 3 3 3] [rd (read-rd) @#'rd (var-get #'rd)]))
    (dotimes [i 50] (alter-var-root #'rd inc) (read-rd))
    (is (= [53 53] [rd (read-rd)])))
  (testing "a value read from a var and kept outlives the var's next root"
    (let [x kv]
      (alter-var-root #'kv (constantly [4]))
      (dotimes [i 2000] (vec (range 40)))
      (is (= [1 2 3] x))
      (is (= [4] kv)))))

;; ── (e) concurrent alter-meta!: N futures x K updates end at N*K ───────────────────────────────────────────────────────
(def cm 0)
(defn bump-meta-k [k] (loop [i 0] (if (< i k) (do (alter-meta! #'cm update :n (fnil inc 0)) (recur (inc i))) i)))
(deftest e-concurrent-alter-meta-loses-no-update
  (testing "4 futures x 500 (alter-meta! #'cm update :n inc): :n ends at 2,000"
    (reset-meta! #'cm {:n 0})
    (let [fs (loop [i 0 acc []] (if (< i 4) (recur (inc i) (conj acc (thread-future (fn [] (bump-meta-k 500))))) acc))
          ns (mapv thread-join fs)]
      (is (= [500 500 500 500] ns))
      (is (= 2000 (:n (meta #'cm))) (str "a lost update: " (:n (meta #'cm)) " after 2,000 alter-meta!s")))))

;; ── (f) .alterRoot is the var's swap (Y1's): f runs inside it ───────────────────────────────────────────────────────────
(def ar 0)
(def ar-calls (atom 0))
(deftest f-alterRoot-re-runs-f-on-a-lost-swap
  (testing "a write landing while .alterRoot's f runs makes the swap lose: f runs again, and neither write is lost"
    (.alterRoot #'ar (fn [x d]
                       (when (= 1 (swap! ar-calls inc))
                         (alter-var-root #'ar + 10))
                       (+ x d))
                (seq [1]))
    (is (= 2 @ar-calls) "f ran twice")
    (is (= 11 ar) "the nested +10 and the outer +1 both stand")))
