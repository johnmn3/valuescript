(ns nth-errors-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Lane p666 (campaign remainder): every way a program's `nth` fails is a program throw with the language's message,
;; and `ex-message` reads that message.
;;
;; MEASURED before (base ff67a6a0, the landing 613a3c58; LANE-STATUS-p666.md §1): a receiver `nth` has no reading for
;; (a map, a set, a number, ...), a non-number index on any non-vector, and a NaN index trapped (rc 134, no `try`
;; catches a trap) in vs.core/coll-nth-total — a kept member, the frozen pair's body, whose `(throw (js/TypeError. …))`
;; sites are bare `unreachable`s. The out-of-range throws were caught, but the caught value is the message string and
;; `ex-message` answered nil for it. `nth` by value at two arguments (`apply`, `mapv`, a fn param) trapped in
;; invoke/d2 for every receiver; the 3-argument form trapped on a non-number, fractional, NaN or infinite index, and
;; `(nth "abc" 5 nil)` threw where a vector's and a list's read answer nil.
;; The messages are the total path's own (core.vs coll-nth-total, $k7nthv): "nth: index out of bounds: <i>",
;; "nth: index must be a number, got <typeof>", "nth: unsupported collection type 0x<type-byte>",
;; "nth: can't apply to <typeof>".
;;
;; THIS FILE CANNOT PASS UNTIL A BAKE CARRIES THE CHANGE (core.vs coll-nth-checked, prog--nth--2, prog--nth--3;
;; program-runtime prog:ex-message/1). On a builder without it the first trapping read walls the whole run (rc 134).
;; Thunks are `(fn [] …)`, never `#(…)`.

(defn- caught
  "[:returned v] when thunk f returns v, [:threw m] when it throws — m the thrown value's ex-message"
  [f]
  (try [:returned (f)] (catch :default e [:threw (ex-message e)])))

(defn- thrown
  "the value thunk f throws, as the catch receives it (:returned when it throws nothing)"
  [f]
  (try (do (f) :returned) (catch :default e e)))

(deftest the-eight-probes
  (testing "a receiver nth has no reading for throws catchably (probes 1, 2, 6)"
    (is (= [:threw "nth: unsupported collection type 0xed"] (caught (fn [] (nth {:a 1} 0)))))
    (is (= [:threw "nth: can't apply to number"] (caught (fn [] (nth 42 0)))))
    (is (= [:threw "nth: unsupported collection type 0xee"] (caught (fn [] (nth #{1 2} 0))))))
  (testing "an index out of range: the message reaches ex-message (probes 3, 4, 5)"
    ;; a string's read past its end is String.charAt's StringIndexOutOfBoundsException, the JVM's message (UP1 2c)
    (is (= [:threw "Index 5 out of bounds for length 3"] (caught (fn [] (nth "abc" 5)))))
    (is (= [:threw "nth: index out of bounds: 5"] (caught (fn [] (nth [1 2] 5)))))
    (is (= [:threw "nth: index out of bounds: 5"] (caught (fn [] (nth (list 1 2) 5))))))
  (testing "a non-number index (probe 8)"
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth [1 2] :k))))))
  (testing "the supported reads answer as before (probe 7; a type with no nth refuses a not-found too, UP1 B3 — below)"
    (is (= [\b 2 nil] [(nth "abc" 1) (nth (list 1 2) 1) (nth nil 0)]))))

;; UP1 A3 (the exception model): the caught value is a Throwable carrying its JDK class and the message
(deftest the-caught-value-is-a-throwable-with-the-message
  (is (= {:vs-type "java.lang.IndexOutOfBoundsException" :message "nth: index out of bounds: 5"} (thrown (fn [] (nth [1 2] 5)))))
  (is (= {:vs-type "java.lang.UnsupportedOperationException" :message "nth: unsupported collection type 0xed"}
         (thrown (fn [] (nth {:a 1} 0)))))
  (is (= nil (try (nth [1 2] 5) (catch :default e (ex-data e))))))

(deftest receivers-with-no-reading
  (testing "every index, catchably"
    (is (= [:threw "nth: unsupported collection type 0xed"] (caught (fn [] (nth {:a 1} 5)))))
    (is (= [:threw "nth: unsupported collection type 0xed"] (caught (fn [] (nth {:a 1} -1)))))
    (is (= [:threw "nth: unsupported collection type 0xed"]
           (caught (fn [] (nth (hash-map 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18) 0)))))
    (is (= [:threw "nth: unsupported collection type 0xed"] (caught (fn [] (nth (sorted-map 1 2) 0)))))
    (is (= [:threw "nth: unsupported collection type 0xee"] (caught (fn [] (nth (sorted-set 1 2) 0)))))
    (is (= [:threw "nth: can't apply to number"] (caught (fn [] (nth 1.5 0)))))
    (is (= [:threw "nth: can't apply to boolean"] (caught (fn [] (nth true 0)))))
    (is (= [:threw "nth: can't apply to function"] (caught (fn [] (nth (fn [] 1) 0)))))
    (is (= [:threw "nth: can't apply to object"] (caught (fn [] (nth (atom 1) 0)))))
    (is (= [:threw "nth: can't apply to bigint"] (caught (fn [] (nth 1N 0))))))
  ;; UP1 B3: nth/3 of a type with no nth is Clojure's RT.nthFrom — UnsupportedOperationException "nth not supported on
  ;; this type: <simple class name>", a not-found or not (the board's c5228 c5229); only a negative index answers the
  ;; not-found. This testing block pinned the old leniency (the not-found answered) until then.
  (testing "a type with no nth refuses, with a not-found or nil for it; a negative index answers the not-found"
    (is (= [:threw "nth not supported on this type: PersistentHashSet"] (caught (fn [] (nth #{1 2} 0 :nf)))))
    (is (= [:threw "nth not supported on this type: Atom"] (caught (fn [] (nth (atom 1) 5 :nf)))))
    (is (= [:threw "nth not supported on this type: PersistentArrayMap"] (caught (fn [] (nth {:a 1} 0 :nf)))))
    (is (= [:threw "nth not supported on this type: Long"] (caught (fn [] (nth 42 0 :nf)))))
    (is (= [:threw "nth not supported on this type: PersistentArrayMap"] (caught (fn [] (nth {:a 1} 0 nil)))))
    (is (= [:threw "nth not supported on this type: Long"] (caught (fn [] (nth 42 0 nil)))))
    (is (= [:returned :nf] (caught (fn [] (nth #{1 2} -1 :nf)))))))

(deftest non-number-indexes
  (testing "two arguments, every receiver but a vector's own arm"
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth "abc" :k)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth "abc" nil)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth (list 1 2) :k)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth (seq [1 2]) :k)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth (map inc [1 2]) :k)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth (transient [1 2]) :k)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth {:a 1} :k)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth nil :k)))))
    (is (= [:threw "nth: index must be a number, got bigint"] (caught (fn [] (nth (list 1 2) 1N))))))
  (testing "three arguments"
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth [1 2] :k :nf)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth "abc" :k :nf)))))
    (is (= [:threw "nth: index must be a number, got object"] (caught (fn [] (nth (list 1 2) :k :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth nil :k :nf)))) "nil answers the not-found, as before")))

(deftest nan-infinite-and-fractional-indexes
  (testing "two arguments: NaN is out of range, as a vector's read says"
    (is (= [:threw "nth: index out of bounds: NaN"] (caught (fn [] (nth [1 2] ##NaN)))))
    (is (= [:threw "nth: index out of bounds: NaN"] (caught (fn [] (nth "abc" ##NaN)))))
    (is (= [:threw "nth: index out of bounds: NaN"] (caught (fn [] (nth (list 1 2) ##NaN)))))
    (is (= [:threw "nth: index out of bounds: NaN"] (caught (fn [] (nth (map inc [1 2]) ##NaN)))))
    (is (= [:returned nil] (caught (fn [] (nth nil ##NaN))))))
  (testing "three arguments: outside the range is the not-found, a fraction inside it reads its truncation"
    (is (= [:returned :nf] (caught (fn [] (nth [1 2] ##NaN :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth [1 2] ##Inf :nf)))))
    (is (= [:returned 2] (caught (fn [] (nth [1 2] 1.5 :nf)))))
    (is (= [:returned 2] (caught (fn [] (nth (list 1 2) 1.5 :nf)))))
    (is (= [:returned 3] (caught (fn [] (nth (map inc [1 2]) 1.5 :nf)))))
    (is (= [:returned 2] (caught (fn [] (nth (lazy-seq [1 2]) 1.5 :nf)))))
    (is (= [:returned \b] (caught (fn [] (nth "abc" 1.5 :nf)))))
    (is (= [:returned :nf] (caught (fn [] (nth "abc" ##NaN :nf)))))
    ;; a map has no nth: Clojure int-casts the NaN index (to 0) and RT.nthFrom refuses the type (UP1 B3; it answered :nf)
    (is (= [:threw "nth not supported on this type: PersistentArrayMap"] (caught (fn [] (nth {:a 1} ##NaN :nf)))))))

(deftest an-explicit-nil-not-found
  (testing "a string's read outside its range is nil, as a vector's and a list's are (it threw)"
    (is (= [nil \b nil] [(nth "abc" 5 nil) (nth "abc" 1 nil) (nth "" 0 nil)]))
    (is (= [nil nil] [(nth [1 2] 5 nil) (nth (list 1 2) 5 nil)]))))

(deftest nth-by-value
  (testing "two arguments through apply, a fn param, mapv, reduce and partial"
    (is (= 1 (apply nth [[1 2] 0])))
    (is (= 2 ((fn [f] (f (list 1 2) 1)) nth)))
    (is (= [1 4] (mapv nth [[1 2] [3 4]] [0 1])))
    (is (= 2 (reduce nth [[[1 2]] 0 1])))
    (is (= 2 ((partial nth [1 2]) 1)))
    (is (= \b (apply nth ["abc" 1]))))
  (testing "its errors are the direct call's"
    (is (= [:threw "nth: index out of bounds: 5"] (caught (fn [] (apply nth [[1 2] 5])))))
    (is (= [:threw "nth: index out of bounds: 5"] (caught (fn [] ((fn [f] (f (list 1 2) 5)) nth)))))
    (is (= [:threw "nth: unsupported collection type 0xed"] (caught (fn [] (apply nth [{:a 1} 0])))))
    (is (= [:threw "nth: can't apply to number"] (caught (fn [] ((fn [f] (f 42 5)) nth))))))
  (testing "three arguments, as before"
    (is (= 1 (apply nth [[1 2] 0 :nf])))
    (is (= :nf (apply nth [[1 2] 5 :nf])))))

(deftest supported-reads-unchanged
  (is (= [10 20 30] [(nth [10 20 30] 0) (nth [10 20 30] 1) (nth [10 20 30] 2)]))
  (is (= [1 2 :nf nil] [(nth (list 1 2) 0) (nth (list 1 2) 1) (nth (list 1 2) 5 :nf) (nth (list 1 2) 5 nil)]))
  (is (= [0 1 2] (mapv (fn [i] (nth (range 3) i)) [0 1 2])))
  (is (= [2 3] [(nth (map inc [1 2]) 0) (nth (map inc [1 2]) 1)]))
  (is (= [1 2] [(nth (seq [1 2]) 0) (nth (cons 1 (list 2)) 1)]))
  (is (= [1 2] [(nth (lazy-seq [1 2]) 0) (nth (lazy-seq (list 1 2)) 1)]))
  (is (= 3 (nth (iterate inc 0) 3)))
  (is (= [:a 1] [(nth (first {:a 1}) 0) (nth (first {:a 1}) 1)]))
  (is (= [2 3] [(nth (subvec [1 2 3] 1) 0) (nth (subvec [1 2 3] 1) 1)]))
  (is (= [1 2] [(nth (transient [1 2]) 0) (nth (transient [1 2]) 1)]))
  (is (= [\a \c] [(nth "abc" 0) (nth "abc" 2)]))
  (is (= [nil nil :nf] [(nth nil 0) (nth nil 5) (nth nil 0 :nf)]))
  (is (= 20 (nth [10 20 30] 1.5)) "a fractional index reads its truncation")
  (is (= [:threw "nth: index out of bounds: -1"] (caught (fn [] (nth (list 1 2) -1)))))
  (is (= [:threw "nth: index out of bounds: 0"] (caught (fn [] (nth (list) 0)))))
  (is (= [:threw "Index 0 out of bounds for length 0"] (caught (fn [] (nth "" 0)))))
  (is (= [:threw "nth: index out of bounds: 5"] (caught (fn [] (nth (range 3) 5))))))

(deftest ex-message-of-the-languages-own-errors
  (testing "a raise's message is its message; a thrown string is no Throwable, so it has none (UP1 A3)"
    (is (= nil (try (throw "plain") (catch :default e (ex-message e)))))
    (is (= "Wrong number of args (1) passed to: bit-and" (try (bit-and 5) (catch :default e (ex-message e))))))
  (testing "ex-info, ex-data and the values that carry no message, as before"
    (is (= ["boom" {:k 1}] (try (throw (ex-info "boom" {:k 1})) (catch :default e [(ex-message e) (ex-data e)]))))
    (is (= nil (try (throw "plain") (catch :default e (ex-data e)))))
    (is (= nil (try (throw :boom) (catch :default e (ex-message e)))))
    (is (= nil (try (throw 42) (catch :default e (ex-message e)))))
    (is (= nil (ex-message nil)))))
