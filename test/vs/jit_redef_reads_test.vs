(ns jit-redef-reads-test
  "A top-level fn defined twice in one unit (L12 round 6's rp: family) is read
   through its var: the later def replaces the earlier for every call and value
   ref that runs after it, in every read shape — direct call, apply, a bare
   value ref, a call between the two defs, multi-arity and rest-param defs.
   Regression for buck-bucket P1 L145: on the base builder every read of the
   name compiled to make-fn-value (the fn: mark standing beside rd: won the
   rewrite head in $sv_fix's symbol arm) and tripped
   `Attempting to call unbound fn` at run, because a twice-defined name has
   no by-name template — its bodies live under $hb_lift's private names and
   its value lives in the var (leg:def.set). $sv_fix now lets rd: win at
   the read, as $sv_walk's IRCall arm already did for the callee rewrite."
  (:require [clojure.test :refer [deftest is]]))

;; the redefined names: each is defined twice at top level, on purpose.
(defn rf [a b c] [a b c])
(defn rf [a b c] [c b a])

(defn rm ([a] [a]) ([a b] [a b]))
(defn rm ([a] [a a]) ([a b] [b a]))

(defn rr [a & r] [a r])
(defn rr [a & r] [r a])

;; a caller defined after both defs: its body reads rf through the var.
(defn rc [a b c] (rf a b c))

(deftest redefined-call-answers-the-later-def
  (is (= [3 2 1] (rf 1 2 3))))

(deftest redefined-value-reads-answer-the-later-def
  (is (= [3 2 1] (apply rf [1 2 3])))
  (is (= [3 2 1] ((deref (var rf)) 1 2 3)))
  (is (fn? rf)))

(deftest redefined-multi-arity-answers-the-later-def
  (is (= [1 1] (rm 1)))
  (is (= [2 1] (rm 1 2))))

(deftest redefined-rest-param-answers-the-later-def
  (is (= [[2 3] 1] (rr 1 2 3))))

(deftest redefined-through-a-later-caller
  (is (= [3 2 1] (rc 1 2 3))))

;; the wide seed shape (P1's redef_wide_call.vs, eve.sorted's wall):
;; four args take the apply-pack call path.
(defn rw [a b c d] [a b c d])
(defn rw [a b c d] [d c b a])

(deftest redefined-wide-call-answers-the-later-def
  (is (= [4 3 2 1] (rw 1 2 3 4))))
