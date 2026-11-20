;; D8 (EVE-IN-LANDING-PLAN §4): a multi-arity fn called with four or more args at macro time. In THE SESSION a call of
;; four to eight args reaches the fn's value as ONE call pack ('pak '); the multi-arity value ('afn ', program-runtime
;; fobj_call) picked its arm by that one argument — the 1-arg arm got the pack, or `Wrong number of args (1) passed to
;; a fn` — which stopped every eve/deftype expansion (eve.deftype-proto.emission/register-sister-form: arities 3 and 4).
;; JVM Clojure 1.12.0: D8 [[:three 1 2 3] [:four 1 2 3 4] [:five 1 2 3 4 5] [:many 1 2 3 4 (5 6)] [:many 1 2 3 4 nil]]
(ns d8.main)
(defn ms ([a b c] [:three a b c]) ([a b c d] [:four a b c d]))
(defn m5 ([a] [:one a]) ([a b c d e] [:five a b c d e]))
(defn mv ([a] [:one a]) ([a b c d & r] [:many a b c d r]))
(defmacro q [] (list 'quote [(ms 1 2 3) (ms 1 2 3 4) (m5 1 2 3 4 5) (mv 1 2 3 4 5 6) (mv 1 2 3 4)]))
(println "D8" (q))
