;; D6 (EVE-IN-LANDING-PLAN §4): a closure whose captures + params pass 3, CALLED AT MACRO TIME — the fn a macro's body
;; hands to reduce / map / sort-by. A fn loaded into the running compiler is reached through its row's entries
;; (invoke.d0-d3, vs.wasm.encode/invoke-bodies!), which past a lifted arity of 3 were `unreachable` but the packed one:
;; THE SESSION trapped (`wasm trap: unreachable`), as it did expanding eve/deftype. JVM Clojure 1.12.0:
;; D6 336 [[1 10 100] [2 10 100]] 1222 (:a :b) 15
(ns d6.main)
(defn sum2 [a b xs] (reduce (fn [acc x] (+ acc x a b)) 0 xs))                         ;; 2 captures + 2 params
(defn tag2 [a b xs] (mapv (fn [x] [x a b]) xs))                                       ;; 2 captures + 1 param ... 3
(defn sum3 [a b c xs] (reduce (fn [acc x] (+ acc x a b c)) 0 xs))                     ;; 3 captures + 2 params
(defn keyed [a b c d] (map (fn [k] (get {a :a b :b c :x d :y} k)) [a b]))             ;; 4 captures + 1 param
(defn five [a b c d e] ((fn [] (+ a b c d e))))                                       ;; 5 captures + 0 params
(defmacro m [] (list 'quote [(sum2 10 100 [1 2 3]) (tag2 10 100 [1 2]) (sum3 1 10 100 [500 500])
                             (keyed 1 2 3 4) (five 1 2 3 4 5)]))
(let [[a b c d e] (m)] (println "D6" a b c d e))
