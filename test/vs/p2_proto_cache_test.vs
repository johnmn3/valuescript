;; P2 (docs/perf-research/GEOMEAN-LEVERS.md §4.2, 2026-12-03): THE PROTOCOL CALL-SITE CACHE. A protocol method's body
;; is (vs.core/rt-ptc-call<k> "<ns>/<P>--vs-t-<m>" this …) or ((vs.core/rt-ptc-fn …) this …) (macros.vs
;; expand-defprotocol-leg): this thread's cache answers the receiver's type's impl while the table var's root and the
;; table's value are the ones it filled under (program_runtime.vs rt-ptc-*). These pin the answers the cache must never
;; change: every receiver kind, every arity shape, an impl added or replaced after calls filled the cache, a protocol
;; redefined after calls (the table var's root moves), another thread's calls, and Clojure's miss message.
(ns p2-proto-cache-test
  "The protocol call-site cache answers exactly what the lookup answers."
  (:require [clojure.test :refer [deftest testing is]]))

(defprotocol Shape
  (area [s])
  (scale [s k])
  (span [s a b])
  (wide [s a b c])                  ;; four params: the fn value applied (rt-ptc-fn)
  (sides [s] [s k]))                ;; two arities: an arm each over rt-ptc-fn

(defrecord Sq [n])
(deftype Circ [r])
(defrecord Tri [b h])               ;; no impl of its own until below: Object's
(defrecord Lonely [x])              ;; never extended to Shape or Quiet

(extend-protocol Shape
  Sq
  (area [s] (* (:n s) (:n s)))
  (scale [s k] (->Sq (* (:n s) k)))
  (span [s a b] [:sq (:n s) a b])
  (wide [s a b c] [:sq a b c])
  (sides ([s] 4) ([s k] (* 4 k)))
  Circ
  (area [c] (* 3 (.-r c) (.-r c)))
  (scale [c k] (Circ. (* (.-r c) k)))
  (span [c a b] [:circ (.-r c) a b])
  (wide [c a b d] [:circ a b d])
  (sides ([c] 0) ([c k] 0))
  String
  (area [s] (count s))
  (span [s a b] [:str s a b])
  Number
  (area [x] (* x 10))
  (span [x a b] [:num x a b])
  nil
  (area [_] :nil-area)
  (span [_ a b] [:nil a b])
  Object
  (area [_] :default-area)
  (span [_ a b] [:default a b])
  (sides ([_] :default-sides) ([_ k] [:default-sides k])))

(defn total-area [xs]
  (loop [xs xs acc 0]
    (if (seq xs) (recur (rest xs) (+ acc (area (first xs)))) acc)))

;; an impl ADDED after calls: Tri answered Object's impl first (the cache fills only from a type's own entry)
(def tri-before (let [t (->Tri 3 4)] [(area t) (area t) (area t)]))
(extend-type Tri Shape (area [t] (/ (* (:b t) (:h t)) 2)))
(def tri-after (let [t (->Tri 3 4)] [(area t) (area t)]))

;; an impl REPLACED after calls filled the cache: extend-type, then extend, on a deftype and on a record
(defprotocol Ping (ping [x]))
(deftype Bell [])
(defrecord Gong [])
(extend-type Bell Ping (ping [_] :bell-1))
(extend-type Gong Ping (ping [_] :gong-1))
(def ping-1 (let [b (Bell.) g (->Gong)] [(ping b) (ping b) (ping b) (ping g) (ping g) (ping g)]))
(extend-type Bell Ping (ping [_] :bell-2))
(extend-type Gong Ping (ping [_] :gong-2))
(def ping-2 (let [b (Bell.) g (->Gong)] [(ping b) (ping b) (ping g) (ping g)]))
(extend Bell Ping {:ping (fn [_] :bell-3)})
(extend Gong Ping {:ping (fn [_] :gong-3)})
(def ping-3 (let [b (Bell.) g (->Gong)] [(ping b) (ping b) (ping g) (ping g)]))

;; the PROTOCOL redefined after calls filled the cache: its table var's root is a new table
(defprotocol Re (re [x]))
(deftype Box [])
(extend-type Box Re (re [_] :first))
(def re-1 (let [b (Box.)] [(re b) (re b) (re b)]))
(defprotocol Re (re [x]))
(def re-between (try (re (Box.)) (catch :default e (ex-message e))))
(extend-type Box Re (re [_] :second))
(def re-2 (let [b (Box.)] [(re b) (re b)]))

;; the miss: no impl and no default
(defprotocol Quiet (hush [x]))
(extend-type Sq Quiet (hush [_] :sq))

(defn- msg [f] (try (f) :no-throw (catch IllegalArgumentException e (ex-message e))))

(deftest records-and-deftypes
  (testing "a record's and a deftype's own impls, called again and again (the cache filled, then hit)"
    (is (= [9 9 9 9] (mapv area [(->Sq 3) (->Sq 3) (->Sq 3) (->Sq 3)])))
    (is (= 900 (total-area (repeat 100 (->Sq 3)))))
    (is (= [12 12 12] (mapv area [(Circ. 2) (Circ. 2) (Circ. 2)])))
    (is (= 1200 (total-area (repeat 100 (Circ. 2))))))
  (testing "two types through one call site, alternating"
    (is (= [9 12 9 12 9 12] (mapv area [(->Sq 3) (Circ. 2) (->Sq 3) (Circ. 2) (->Sq 3) (Circ. 2)])))
    (is (= 1050 (total-area (take 100 (cycle [(->Sq 3) (Circ. 2)]))))))
  (testing "every arity shape"
    (is (= 6 (:n (scale (->Sq 3) 2))))
    (is (= 4 (.-r (scale (Circ. 2) 2))))
    (is (= [:sq 3 :a :b] (span (->Sq 3) :a :b)))
    (is (= [:circ 2 :a :b] (span (Circ. 2) :a :b)))
    (is (= [:sq 1 2 3] (wide (->Sq 3) 1 2 3)))
    (is (= [:circ 1 2 3] (wide (Circ. 2) 1 2 3)))
    (is (= [4 8 4 8] [(sides (->Sq 3)) (sides (->Sq 3) 2) (sides (->Sq 3)) (sides (->Sq 3) 2)]))
    (is (= [0 0] [(sides (Circ. 2)) (sides (Circ. 2) 5)]))))

(deftest strings-numbers-nil-and-the-default
  (testing "the kinds extend-protocol names"
    (is (= [4 4] [(area "abcd") (area "abcd")]))
    (is (= [:str "s" 1 2] (span "s" 1 2)))
    (is (= [50 50] [(area 5) (area 5)]))
    (is (= [:num 5 1 2] (span 5 1 2)))
    (is (= [:nil-area :nil-area] [(area nil) (area nil)]))
    (is (= [:nil 1 2] (span nil 1 2))))
  (testing "a value no impl names reaches Object's"
    (is (= [:default-area :default-area] [(area :kw) (area :kw)]))
    (is (= [:default 1 2] (span :kw 1 2)))
    (is (= [:default-sides [:default-sides 3]] [(sides "s") (sides "s" 3)])))
  (testing "a record with no impl of that method reaches Object's, its own impls unchanged"
    (is (= [:default-area :default-area] [(area (->Lonely 1)) (area (->Lonely 1))]))
    (is (= [:default-sides [:default-sides 2] :default-sides]
           [(sides (->Tri 1 2)) (sides (->Tri 1 2) 2) (sides (->Tri 1 2))]))))

(deftest an-impl-added-after-calls
  (testing "Tri answered Object's impl, then its own once extended"
    (is (= [:default-area :default-area :default-area] tri-before))
    (is (= [6 6] tri-after))
    (is (= [6 6] [(area (->Tri 3 4)) (area (->Tri 3 4))]))))

(deftest an-impl-replaced-after-calls
  (testing "extend-type, then extend, of a deftype and of a record: each next call answers the newest impl"
    (is (= [:bell-1 :bell-1 :bell-1 :gong-1 :gong-1 :gong-1] ping-1))
    (is (= [:bell-2 :bell-2 :gong-2 :gong-2] ping-2))
    (is (= [:bell-3 :bell-3 :gong-3 :gong-3] ping-3))
    (is (= [:bell-3 :gong-3] [(ping (Bell.)) (ping (->Gong))]))))

(deftest a-protocol-redefined-after-calls
  (testing "the redefined protocol has no impl until extended again, then the new one"
    (is (= [:first :first :first] re-1))
    (is (string? re-between))
    (is (.startsWith re-between "No implementation of method: :re of protocol: #'p2-proto-cache-test/Re found for class: "))
    (is (.endsWith re-between ".Box"))
    (is (= [:second :second] re-2))
    (is (= :second (re (Box.))))))

(deftest another-thread
  (testing "a future's calls answer as this thread's (its own cache)"
    (is (= 9 @(future (area (->Sq 3)))))
    (is (= 900 @(future (total-area (repeat 100 (->Sq 3))))))
    (is (= [:bell-3 :gong-3 :bell-3] @(future [(ping (Bell.)) (ping (->Gong)) (ping (Bell.))])))))

(deftest the-miss-is-clojures
  (testing "the receiver's own impl, then values with none: the same IllegalArgumentException as before"
    (is (= [:sq :sq] [(hush (->Sq 1)) (hush (->Sq 1))]))
    (is (thrown-with-msg? IllegalArgumentException
          #"No implementation of method: :hush of protocol: #'p2-proto-cache-test/Quiet found for class: java.lang.Long"
          (hush 42)))
    (is (= "No implementation of method: :hush of protocol: #'p2-proto-cache-test/Quiet found for class: java.lang.String"
           (msg #(hush "s"))))
    (is (= "No implementation of method: :hush of protocol: #'p2-proto-cache-test/Quiet found for class: nil"
           (msg #(hush nil))))
    (let [m (msg #(hush (->Lonely 1)))]
      (is (.startsWith m "No implementation of method: :hush of protocol: #'p2-proto-cache-test/Quiet found for class: "))
      (is (.endsWith m ".Lonely")))
    (testing "a cached call never answers for another type"
      (is (= :sq (hush (->Sq 2))))
      (is (= ".Lonely" (let [m (msg #(hush (->Lonely 2)))] (subs m (- (count m) 7)))))
      (is (= :sq (hush (->Sq 2)))))))
