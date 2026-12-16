(ns l07-c1-stmt-swap-known-fn-test
  "L07 C1 residue (post-swap-stmt, chain-blocking P0) -- a STATEMENT-position `swap!` of a known fn with operands
   (conj, assoc, dissoc, update) stores the atom a raw pointer on the integration tip's builders instead of the value.

   MEASURED 2026-10-14 (ET): `(let [a (atom [])] (swap! a conj 1) @a)` answers 37015488 on chain18's gen2
   (<chain>/c18/gen2.wasm, corpus c66ea817b) and 37011328 on chain15's gen2 (49be59d30); `(vector? @a)` is
   false, `(number? @a)` true, and a second statement swap throws \"conj: not a collection: number\". The value-position
   swap! (`prog--swap!--3`, `prog-h-state-commit-loop!`), swap-vals!, `(swap! a inc)` and the swap of an unknown fn
   (`prog-h-state-swap-loop!`) all answer the value.
   Root cause (read and bisected by probe, the post-swap-stmt record):
   the analyzer's statement rewrite calls `prog-h-state-swap-stmt3/4`, which tail into `prog-h-state-commit-loop-w!` --
   a closure-less defn of EIGHT params, which the compiler frames as a host-call (wext) fn, the one frame whose
   let-binding type inference (`vs.jit-wasm/call-external`) stops at three arguments: `nv`, the result of the
   seven-argument `prog-h-state-pinned-apply`, was typed a raw i32 and returned boxed as an integer -- the slab offset,
   as a number. The same shape is vs/src/vs/toolchain/manifest.vs `source-digests` (`(swap! cache assoc path t)` in a
   let body): `RUN-TRIP form 232 throw {:vs-type \"java.lang.ClassCastException\", :message \"42942848\"}` from
   `bash vs/scripts/check-artifact-freshness` on chain18's builder.
   Plan: the L07 plan C1 (gap ATOM-01: the statement entries share the CAS-retry driver)."
  (:require [clojure.test :refer [deftest testing is]]))

(defn- memo-into
  "the toolchain manifest's shape: a statement `swap!` of `assoc` with two operands in a let body, then the value"
  [cache path]
  (let [t (str "t:" path)]
    (swap! cache assoc path t)
    t))

(deftest statement-swap-conj-stores-the-value
  (testing "ATOM-01: (swap! a conj 1) in statement position, then the deref"
    (let [a (atom [])]
      (swap! a conj 1)
      (is (= [1] @a))
      (is (vector? @a) "the atom holds a vector, not a slab offset")
      (swap! a conj 2)
      (is (= [1 2] @a) "a second statement swap conj's onto the vector"))))

(deftest statement-swap-assoc-stores-the-value
  (testing "ATOM-01: (swap! a assoc :k 1) in statement position"
    (let [a (atom {})]
      (swap! a assoc :k 1)
      (is (= {:k 1} @a))
      (is (map? @a)))))

(deftest statement-swap-dissoc-stores-the-value
  (testing "ATOM-01: (swap! a dissoc :k) in statement position"
    (let [a (atom {:k 1 :j 2})]
      (swap! a dissoc :k)
      (is (= {:j 2} @a)))))

(deftest statement-swap-update-stores-the-value
  (testing "ATOM-01: (swap! a update :n inc) in statement position"
    (let [a (atom {:n 1})]
      (swap! a update :n inc)
      (is (= {:n 2} @a)))))

(deftest statement-swap-in-a-do-and-a-fn-body
  (testing "ATOM-01: the statement forms the analyzer rewrites -- a do, a let body, a fn body, a map's fn"
    (let [a (atom [])]
      (do (swap! a conj :x) nil)
      (is (= [:x] @a))
      (is (= [1 2 3] (into [] (map (fn [x] (swap! a conj x) x)) [1 2 3])))
      (is (= [:x 1 2 3] @a)))))

(deftest statement-swap-of-a-let-bound-memo-table
  (testing "ATOM-01: the manifest tool's shape (vs/src/vs/toolchain/manifest.vs source-digests)"
    (let [cache (atom {})]
      (is (= "t:p" (memo-into cache "p")))
      (is (= "t:q" (memo-into cache "q")))
      (is (= {"p" "t:p" "q" "t:q"} @cache)))))

(deftest value-position-swap-is-the-control
  (testing "the value-position swap! (prog-h-state-commit-loop!) answers the value on every builder"
    (let [a (atom [])]
      (is (= [1] (swap! a conj 1)))
      (is (= [1] @a))
      (is (= {:k 1} (swap! (atom {}) assoc :k 1))))))

;; P8 past 2^31 (landing C, 2026-12-03): rt-swap-add2 takes a Long past i32 — the i64 sum, a long overflow left to `+`,
;; which answers as `+` does: it wraps, or under --long-overflow throw throws "long overflow" and the atom keeps its
;; value (type-system unit N, 2026-12-11; before it: "integer overflow" in every program)
(deftest swap-plus-past-two-to-the-31
  (let [a (atom 2147483640)]
    (dotimes [_ 20] (swap! a + 1))
    (is (= 2147483660 @a))
    (swap! a + 4294967296)
    (is (= 6442450956 @a))
    (swap! a + -6442450956)
    (is (= 0 @a)))
  (let [b (atom 9223372036854775807)]
    (if (= :throw (vs.core/long-overflow-mode))
      (do (is (= "long overflow" (try (swap! b + 1) (catch ArithmeticException e (ex-message e)))))
          (is (= 9223372036854775807 @b)))
      (do (is (= -9223372036854775808 (swap! b + 1)))
          (is (= -9223372036854775808 @b)))))
  (is (= 1.5 (swap! (atom 1) + 0.5))))
