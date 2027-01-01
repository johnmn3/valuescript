;; core_any_count_as_values_test.vs — a core function called as a value with four or more arguments: through `apply`, held
;; by a local, as an argument of `map`, from inside a closure and on another thread, against the answer of the direct call
;; (the expected values are Clojure 1.12.0's). Such a call is one pack of its arguments ($calln, program_runtime.vs) and
;; the link's packed arm for the name (boot.vs $lk_pkarm) finds the function the direct call finds: the row of that count,
;; or the any-count row (core.vs `prog--<name>--&`). MEASURED before (2026-12-26, pair 12eacccabeb68a19): $calln refused
;; every core name that `apply`'s own rules (core.vs prog-h-hof-applyrest) do not serve — `(apply sorted-set-by > [1 2 3])`
;; threw "Wrong number of args (4) passed to a fn" — and an any-count row that was reached got the pack itself in place of
;; a vector: `(apply clojure.set/union xs)` over four to eight sets threw "Don't know how to create ISeq from: object".
;; `refusals` holds what the old rule protected: a count the function does not have is the arity error, never a wrong answer
(ns core-any-count-as-values-test
  (:refer-clojure :exclude [partition])
  (:require [clojure.pprint :as pp]
            [clojure.set :as set]
            [clojure.test :refer [deftest is]]))

(defn by-apply [f & args] (apply f args))

(defn held [f & args]
  (let [[a b c d e g h i j] args]
    (case (count args)
      4 (f a b c d)
      5 (f a b c d e)
      6 (f a b c d e g)
      7 (f a b c d e g h)
      8 (f a b c d e g h i)
      9 (f a b c d e g h i j))))

(defn mapped [f & args] (first (apply map f (map vector args))))

(defn closed [f & args] (let [g (fn [on] (when on (apply held f args)))] (g true)))

(defn ways "what t answers with each of the four ways to call a value" [t] (mapv t [by-apply held mapped closed]))

(defn each [x] [x x x x])

(deftest sets
  (is (= (each #{1 2 3 4}) (ways (fn [call] (call set/union #{1} #{2} #{3} #{4})))))
  (is (= (each #{1 2 3 4 5 6 7 8}) (ways (fn [call] (call set/union #{1} #{2} #{3} #{4} #{5} #{6} #{7} #{8})))))
  (is (= (each #{1 2 3 4 5 6 7 8 9}) (ways (fn [call] (call set/union #{1} #{2} #{3} #{4} #{5} #{6} #{7} #{8} #{9})))))
  (is (= (each #{9}) (ways (fn [call] (call set/intersection #{1 9} #{2 9} #{3 9} #{4 9})))))
  (is (= (each #{9}) (ways (fn [call] (call set/intersection #{1 9} #{2 9} #{3 9} #{4 9} #{5 9} #{6 9} #{7 9} #{8 9} #{9})))))
  (is (= (each #{4 5}) (ways (fn [call] (call set/difference #{1 2 3 4 5} #{1} #{2} #{3})))))
  (is (= (each #{9}) (ways (fn [call] (call set/difference #{1 2 3 4 5 6 7 8 9} #{1} #{2} #{3} #{4} #{5} #{6} #{7} #{8}))))))

(deftest arithmetic
  (is (= (each 10) (ways (fn [call] (call +' 1 2 3 4)))))
  (is (= (each 45) (ways (fn [call] (call +' 1 2 3 4 5 6 7 8 9)))))
  (is (= (each 9223372036854775810N) (ways (fn [call] (call +' 9223372036854775807 1 1 1)))))
  (is (= (each 94) (ways (fn [call] (call -' 100 1 2 3)))))
  (is (= (each 24) (ways (fn [call] (call *' 1 2 3 4))))))

(deftest text
  (is (= (each "1-2-3-") (ways (fn [call] (with-out-str (call printf "%s-%s-%s-" 1 2 3))))))
  (is (= (each "12345678") (ways (fn [call] (with-out-str (call printf "%s%s%s%s%s%s%s%s" 1 2 3 4 5 6 7 8))))))
  (is (= (each "1 2 3") (ways (fn [call] (call pp/cl-format nil "~a ~a ~a" 1 2 3)))))
  (is (= (each "[1 2]") (ways (fn [call] (call pp/write [1 2] :stream nil :pretty false))))))

(deftest sequences
  (is (= (each [[1 4 7] [2 5 8]]) (ways (fn [call] (vec (call sequence (map vector) [1 2] [4 5] [7 8]))))))
  (is (= (each [[1 2 3 4 5 6 7 8]])
         (ways (fn [call] (vec (call sequence (map vector) [1] [2] [3] [4] [5] [6] [7] [8]))))))
  (is (= (each [2 3]) (ways (fn [call] (into [] (call eduction (map inc) (filter some?) (take 2) [1 2 3 4])))))))

(deftest arrays
  (is (= (each [1 1 2])
         (ways (fn [call] (let [z (call make-array Long/TYPE 1 1 2)] [(alength z) (alength (aget z 0)) (alength (aget z 0 0))])))))
  (let [z (object-array [(object-array [(object-array [7 8]) nil]) nil])]
    (is (= (each 8) (ways (fn [call] (call aget z 0 0 1)))))
    (is (= (each 5) (ways (fn [call] (aset z 0 0 1 0) (call aset z 0 0 1 5) (aget z 0 0 1)))))))

(deftest references
  (is (= (each [5 {:a 1}])
         (ways (fn [call] (let [a (call atom 5 :meta {:a 1} :validator int?)] [@a (meta a)])))
         (ways (fn [call] (let [a (call ref 5 :meta {:a 1} :validator int?)] [@a (meta a)])))
         (ways (fn [call] (let [a (call agent 5 :meta {:a 1} :validator int?)] [@a (meta a)])))))
  (is (= (each [1 2])
         (ways (fn [call] (let [r (ref [])] (dosync (call alter r conj 1 2)) @r)))
         (ways (fn [call] (let [r (ref [])] (dosync (call commute r conj 1 2)) @r)))))
  (is (= (each [1 2 3 4 5 6 7])
         (ways (fn [call] (let [r (ref [])] (dosync (call alter r conj 1 2 3 4 5 6 7)) @r)))
         (ways (fn [call] (let [r (ref [])] (dosync (call commute r conj 1 2 3 4 5 6 7)) @r))))))

(deftest agents
  (is (= (each [1 2 3 4 5 6 7])
         (ways (fn [call] (let [a (agent [])] (call send a conj 1 2 3 4 5 6 7) (await a) @a)))
         (ways (fn [call] (let [a (agent [])] (call send-off a conj 1 2 3 4 5 6 7) (await a) @a)))))
  (let [a (agent 1)]
    (is (= (each nil) (ways (fn [call] (call await a a a a))) (ways (fn [call] (call await a a a a a a a a a)))))
    (is (= (each true)
           (ways (fn [call] (call await-for 1000 a a a)))
           (ways (fn [call] (call await-for 1000 a a a a a a a a)))))))

(deftest on-another-thread
  (is (= #{1 2 3 4} @(future (by-apply set/union #{1} #{2} #{3} #{4}))))
  (is (= [3 2 1] (vec @(future (held sorted-set-by > 1 2 3)))))
  (is (= [[1 2 3 4]] (vec @(future (mapped sequence (map vector) [1] [2] [3] [4]))))))

(deftest structs-and-sorted
  (is (= (each [:a :b :c :d]) (ways (fn [call] (vec (keys (struct (call create-struct :a :b :c :d) 1)))))))
  (let [s (create-struct :a :b :c :d :e :g :h :i)]
    (is (= (each [1 2 3 nil nil nil nil nil]) (ways (fn [call] (vec (vals (call struct s 1 2 3)))))))
    (is (= (each [1 2 3 4 5 6 7 8]) (ways (fn [call] (vec (vals (call struct s 1 2 3 4 5 6 7 8)))))))
    (is (= (each [1 2 nil nil nil nil nil nil]) (ways (fn [call] (vec (vals (call struct-map s :a 1 :b 2))))))))
  (is (= (each [[2 :b] [1 :a]]) (ways (fn [call] (vec (call sorted-map-by > 1 :a 2 :b))))))
  (is (= (each [3 2 1]) (ways (fn [call] (vec (call sorted-set-by > 1 2 3))))))
  (is (= (each [8 7 6 5 4 3 2 1]) (ways (fn [call] (vec (call sorted-set-by > 1 2 3 4 5 6 7 8)))))))

(deftest calls
  (is (= (each [0 1 2 3]) (ways (fn [call] (vec (call pcalls (fn [] 0) (fn [] 1) (fn [] 2) (fn [] 3))))))))

(defprotocol One (one [x]))
(defprotocol Two (two [x]))
(deftype Ty [a])

(deftest protocols
  (is (= (each [:first :second])
         (ways (fn [call] (call extend Ty One {:one (fn [_] :first)} Two {:two (fn [_] :second)}) [(one (Ty. 1)) (two (Ty. 1))])))))

(deftest exact-counts
  (is (= (each [[1 2] [3 :p]]) (ways (fn [call] (mapv vec (call clojure.core/partition 2 2 [:p] [1 2 3]))))))
  (is (= (each [7 8 9]) (ways (fn [call] ((call fnil vector 7 8 9) nil nil nil)))))
  (is (= (each 9) (ways (fn [call] (call transduce (map inc) + 0 [1 2 3])))))
  (is (= (each [2 3]) (ways (fn [call] (vec (call subseq (sorted-set 1 2 3 4) > 1 < 4)))))))

;; ── what stays refused ──

(defn wrong "the count the arity error t throws names, else what t answers" [t]
  (try (t)
       (catch clojure.lang.ArityException e (parse-long (second (re-find #"^Wrong number of args \((\d+)\)" (ex-message e)))))))

(defn partition [& xs] [:mine (vec xs)])
(defn two [a b] [a b])
(defn arms ([a] [:one a]) ([a b c d e] [:five a b c d e]) ([a b c d e f g & more] [:seven (vec more)]))

(deftest refusals
  (is (= (each 4)
         (ways (fn [call] (wrong (fn [] (call inc 1 2 3 4)))))
         (ways (fn [call] (wrong (fn [] (call count [1] [2] [3] [4])))))
         (ways (fn [call] (wrong (fn [] (call first [1] [2] [3] [4])))))
         (ways (fn [call] (wrong (fn [] (call cons 1 2 3 4)))))
         (ways (fn [call] (wrong (fn [] (call set/subset? #{1} #{1} #{1} #{1})))))
         (ways (fn [call] (wrong (fn [] (call two 1 2 3 4)))))
         (ways (fn [call] (wrong (fn [] (call arms 1 2 3 4)))))))
  (is (= (each 5) (ways (fn [call] (wrong (fn [] (call fnil + 1 2 3 4)))))))
  (is (= (each 6) (ways (fn [call] (wrong (fn [] (call arms 1 2 3 4 5 6)))))))
  (is (= (each 9)
         (ways (fn [call] (wrong (fn [] (call inc 1 2 3 4 5 6 7 8 9)))))
         (ways (fn [call] (wrong (fn [] (call two 1 2 3 4 5 6 7 8 9))))))))

(deftest refusals-by-name
  ;; names this program never writes as values: no packed arm of the link answers for them, the chain's own refusal does
  (is (= 4 (wrong (fn [] (apply (resolve 'pop) [[1] [2] [3] [4]])))))
  (is (= 9 (wrong (fn [] (apply (resolve 'pop) (range 9)))))))

(deftest through-vars
  (is (= [:five 1 2 3 4 5] (apply #'arms [1 2 3 4 5]) ((deref #'arms) 1 2 3 4 5)))
  (is (= [:seven [8 9]] (apply #'arms (range 1 10))))
  (is (= [3 2 1] (vec (apply #'sorted-set-by > [1 2 3])) (vec ((deref #'sorted-set-by) > 1 2 3))))
  (is (= 4 (wrong (fn [] (apply #'arms [1 2 3 4]))) (wrong (fn [] (apply #'inc [1 2 3 4]))))))

;; a call of the fn of a ^:dynamic or ^:redef var goes through the var, its four to eight arguments one pack ($redef_pack):
;; whatever stands there, a core fn's value or a multimethod, takes the pack as a call of that count, never as one argument
(defn ^:dynamic d4 [a b c d] [:old a b c d])
(defn ^:dynamic d8 [a b c d e f g h] [:old a h])
(defn ^:redef r4 [a b c d] [:old a b c d])
(defn ^:redef r8 [a b c d e f g h] [:old a h])
(defn call-d4 [a] (d4 a 3 1 2))
(defn call-d8 [a] (d8 a 3 1 2 7 6 5 4))
(defn call-r4 [a] (r4 a 3 1 2))
(defn call-r8 [a] (r8 a 3 1 2 7 6 5 4))
(defmulti area (fn [k & more] k))
(defmethod area :sq [k & more] [:area more])
(defmulti by-kind :kind)
(defmethod by-kind :sq [m] [:kind m])

(deftest through-a-rebound-var
  (is (= [[:old 5 3 1 2] [:old 5 4] [:old 5 3 1 2] [:old 5 4]] [(call-d4 5) (call-d8 5) (call-r4 5) (call-r8 5)]))
  (is (= [[3 2 1] [7 6 5 4 3 2 1]]
         (binding [d4 sorted-set-by d8 sorted-set-by] [(vec (call-d4 >)) (vec (call-d8 >))])
         (with-redefs [r4 sorted-set-by r8 sorted-set-by] [(vec (call-r4 >)) (vec (call-r8 >))])))
  (is (= [[:area [3 1 2]] [:area [3 1 2 7 6 5 4]]]
         (binding [d4 area d8 area] [(call-d4 :sq) (call-d8 :sq)])
         (with-redefs [r4 area r8 area] [(call-r4 :sq) (call-r8 :sq)])))
  (is (= [4 8] (binding [d4 inc d8 inc] [(wrong (fn [] (call-d4 5))) (wrong (fn [] (call-d8 5)))]))))

;; a multimethod that picks by a keyword of its one argument, called first with one, then with a pack
(deftest a-pack-is-no-map-to-a-multimethod
  (is (= [:kind {:kind :sq}] (by-kind {:kind :sq}) (by-kind {:kind :sq})))
  (let [refused (fn [f] (try (f {:kind :sq}) (catch Throwable e :refused)))]
    (is (= [:refused :refused] (binding [d4 by-kind d8 by-kind] [(refused call-d4) (refused call-d8)])))
    (is (= [:refused :refused] (with-redefs [r4 by-kind r8 by-kind] [(refused call-r4) (refused call-r8)])))))

(deftest own-functions
  (is (= (each [:mine [1 2 3 4]]) (ways (fn [call] (call partition 1 2 3 4)))))
  (is (= (each [:mine [1 2 3 4 5 6 7 8 9]]) (ways (fn [call] (call partition 1 2 3 4 5 6 7 8 9)))))
  (is (= (each [:five 1 2 3 4 5]) (ways (fn [call] (call arms 1 2 3 4 5)))))
  (is (= (each [:seven [8 9]]) (ways (fn [call] (call arms 1 2 3 4 5 6 7 8 9))))))
