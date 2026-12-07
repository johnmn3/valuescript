;; var_optout_test.vs — THE LINK's per-var opt-out (D9-15/D9-16; design model-migration-act9-var-optout-design.md):
;; a fn def whose var is ^:dynamic or ^:redef is called through its Var on EVERY link, so `binding` (a ^:dynamic var)
;; and `with-redefs` reach a caller compiled before them, as in Clojure (a plain var is reached as well since — see
;; a-plain-var-is-reached-and-restored; D4-84's `:direct` answer for it no longer holds on the shipped pair).
;; MEASURED before the change (2026-11-02, data/model-migration/act9-a-followon/optout.vs), on the shipped ee761ffa, main's
;; 3967497266143636 and the lazy-keep pair 8154893525939fc0: every opted row answered the OLD body ([:old 1]).
;; Arities: 1 and 3 (the u.W<n> route), 4 (the packed route), 9 and variadic (a spread site past seven args, through
;; redef-apply). Not to be weakened.
;;
;; Run: vs test var_optout
(ns var-optout-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn ^:dynamic d1 [a] [:old a])
(defn ^:dynamic d3 [a b c] [:old a b c])
(defn ^:dynamic d4 [a b c d] [:old a b c d])
(defn ^:dynamic d9 [a b c d e f g h i] [:old a i])
(defn ^:dynamic dv [a & r] [:old a r])
(defn ^:redef r1 [a] [:old a])
(defn ^:redef r4 [a b c d] [:old a b c d])
(defn ^:redef r9 [a b c d e f g h i] [:old a i])
(defn plain1 [a] [:old a])

(defn call-d1 [x] (d1 x))
(defn call-d3 [x] (d3 x 2 3))
(defn call-d4 [x] (d4 x 2 3 4))
(defn call-d9 [x] (d9 x 2 3 4 5 6 7 8 9))
(defn call-dv [x] (dv x 2 3))
(defn call-r1 [x] (r1 x))
(defn call-r4 [x] (r4 x 2 3 4))
(defn call-r9 [x] (r9 x 2 3 4 5 6 7 8 9))
(defn call-plain1 [x] (plain1 x))

(deftest binding-reaches-an-earlier-compiled-caller-of-a-dynamic-var
  (binding [d1 (fn [a] [:new a])
            d3 (fn [a b c] [:new c])
            d4 (fn [a b c d] [:new d])
            d9 (fn [a b c d e f g h i] [:new i])
            dv (fn [a & r] [:new (vec r)])]
    (is (= [:new 1] (call-d1 1)))
    (is (= [:new 3] (call-d3 1)))
    (is (= [:new 4] (call-d4 1)))
    (is (= [:new 9] (call-d9 1)))
    (is (= [:new [2 3]] (call-dv 1))))
  (testing "outside the binding the root answers again"
    (is (= [:old 1] (call-d1 1)))
    (is (= [:old 1 9] (call-d9 1)))))

(deftest with-redefs-reaches-an-earlier-compiled-caller-of-an-opted-var
  (with-redefs [r1 (fn [a] [:new a])
                r4 (fn [a b c d] [:new d])
                r9 (fn [a b c d e f g h i] [:new i])
                d1 (fn [a] [:new-d a])]
    (is (= [:new 1] (call-r1 1)))
    (is (= [:new 4] (call-r4 1)))
    (is (= [:new 9] (call-r9 1)))
    (is (= [:new-d 1] (call-d1 1))))
  (testing "after the form the old body answers again"
    (is (= [:old 1] (call-r1 1)))
    (is (= [:old 1 2 3 4] (call-r4 1)))))

;; a plain var is reached too: with-redefs swaps its root and an earlier-compiled caller reads it, as on the JVM, where
;; a user namespace is not direct-linked (with_redefs_caller_test.vs pins the same at arities 1 3 4 and rest). This case
;; pinned D4-84's `:direct` answer, [:old 1], until 2026-12-04; the shipped pair answers [:new 1], and [:old 1] after.
(deftest a-plain-var-is-reached-and-restored
  (testing "with-redefs reaches a plain var's earlier-compiled caller, and the old body answers after it"
    (with-redefs [plain1 (fn [a] [:new a])]
      (is (= [:new 1] (call-plain1 1))))
    (is (= [:old 1] (call-plain1 1)))))
