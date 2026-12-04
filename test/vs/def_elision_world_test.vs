;; def_elision_world_test.vs — U2.2 L-HOOKFWD, FWD row done-when (PLAN §1 L-HOOKFWD;
;; vs/bench/runs-2026-11-06/u2/u2.2-plan/maps/canonical-form.md, FWD).
;;
;; THE WORLD (this namespace): one data def, `lines`, read by exactly one fold and by nothing
;; else in an evaluated position. The checks below reach it only through the var routes —
;; (var lines), (resolve 'lines), (eval '…) — which name the var as data, so the def-elision
;; edge record (vs.analyzer f6-fwd-*) still proves it at the unit's end.
;;
;; COMPILE-TIME OBSERVATIONS (the pair-3 gate's checks, made when this file is compiled):
;;   VS_F6_FWD=why  prints exactly one line for this world:
;;                    F6-FWD def-elision-world-test/lines
;;                  and NO line for def-elision-world-redef-test/lines (defined twice there:
;;                  a redefined def refuses, below).
;;   VS_F6_FWD=0    silent, and every value asserted here is the same (the record is off;
;;                  the program is unchanged).
;;   unset          on, silent: the same values again.
;;
;; RUNTIME BARS (asserted below; they are the F6 door's acceptance on pair 3, L-ENGINE's
;; F6a/F6c serving the fold from the view): re-running the fold adds at most one live
;; block — the def is not re-materialised — and the fold does not re-pay the split
;; (split-ms ≤ 1).
(ns ^{:vs/repl true} def-elision-world-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))
(defn- now-ms [] (System/currentTimeMillis))

(def text "alpha\nbeta\ngamma\ndelta")
(def lines (str/split-lines text))
(def total (reduce + 0 (map count lines)))

(deftest the-fold-and-the-var
  (testing "the one fold over lines"
    (is (= 19 total)))
  (testing "the var routes each see the vector of lines"
    (is (= ["alpha" "beta" "gamma" "delta"] (var-get (var lines))))
    (is (= ["alpha" "beta" "gamma" "delta"] (var-get (resolve 'lines))))
    (is (= 4 (eval '(count lines))))
    (is (= ["alpha" "beta" "gamma" "delta"] (alter-var-root (var lines) identity)))))

(deftest elision-bars
  (testing "re-running the fold adds at most one live block"
    (let [b (live-blocks)
          v (eval '(reduce + 0 (map count lines)))]
      (is (= 19 v))
      (is (<= (- (live-blocks) b) 1))))
  (testing "the fold does not re-pay the split: split-ms <= 1"
    (let [t0 (now-ms)
          v (eval '(reduce + 0 (map count lines)))]
      (is (= 19 v))
      (is (<= (- (now-ms) t0) 1)))))

;; THE REFUSAL WORLD: `lines` defined twice in one unit. The fold is the same shape, but a
;; redefined def is never forwarded — compiling this file with VS_F6_FWD=why prints no
;; F6-FWD line for this namespace. (Its discharge fires when the tail namespace's form
;; arrives, below.)
(ns def-elision-world-redef-test
  (:require [clojure.string :as str]))

(def text "x\ny")
(def lines (str/split-lines text))
(def lines (str/split-lines "p\nq"))
(def total (reduce + 0 (map count lines)))

;; THE TAIL: this form's arrival closes the redefinition unit above, so its (silent)
;; discharge happens inside the same compile.
(ns def-elision-world-tail)

(def tail-marker 1)
