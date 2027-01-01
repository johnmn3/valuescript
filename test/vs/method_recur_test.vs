(ns method-recur-test
  "A recur to the head of a reify, deftype or defrecord method gives the parameters AFTER the first: the object stays what it
   was. In extend-type and extend-protocol the methods are plain fns, so there a recur gives the object too; a proxy's
   method takes `this` with the others. Every answer is Clojure 1.12's (this file passes there). Every turn counts in
   `turns`, so a wrong recur ends as :ran-away instead of running for ever.
   A recur that gives the object in a reify, deftype or defrecord method does not compile, so no row here can hold it:
   method_recur_refused_test.vs."
  (:require [clojure.test :refer [deftest is]]))

(def turns (atom 0))
(defn away? "counts a turn; true past 40" [] (> (swap! turns inc) 40))
(defn ran [f] (reset! turns 0) (try (f) (catch Exception e (str "threw " (.getMessage e)))))

(defprotocol Down (down [this n] [this n acc]))
(defprotocol Pair (pair [this p]))
(defprotocol Turns (go [this]))

(defn reified [k] (reify Down
                    (down [this n] (cond (away?) :ran-away (= n 0) k :else (recur (dec n))))
                    (down [this n acc] (cond (away?) :ran-away (= n 0) [k acc] :else (recur (dec n) (conj acc n))))))
(deftype Typed [k]
  Down
  (down [this n] (cond (away?) :ran-away (= n 0) k :else (recur (dec n))))
  (down [this n acc] (cond (away?) :ran-away (= n 0) [k acc] :else (recur (dec n) (conj acc n)))))
(defrecord Recorded [k]
  Down
  (down [this n] (cond (away?) :ran-away (= n 0) [k (:k this)] :else (recur (dec n))))
  (down [this n acc] acc))

;; the object after the turns
(deftype Same [k] Down (down [this n] (cond (away?) :ran-away (= n 0) this :else (recur (dec n)))) (down [this n acc] acc))
;; a mutable field written on every turn, and a parameter with a field's name
(deftype Counter [^:unsynchronized-mutable c k]
  Down
  (down [this n] (cond (away?) :ran-away (= n 0) [c k] :else (do (set! c (+ c n)) (recur (dec n)))))
  (down [this k acc] (cond (away?) :ran-away (= k 0) [k acc] :else (recur (dec k) (conj acc k)))))
;; no parameter but the object
(deftype Bare [a] Turns (go [this] (cond (away?) :ran-away (< (swap! a inc) 3) (recur) :else [:turns @a])))

(defmulti many (fn [a b] :x))
(defmethod many :x [a b] (cond (away?) :ran-away (= b 0) a :else (recur (inc a) (dec b))))

(extend-type Long Down
  (down [this n] (cond (away?) :ran-away (= n 0) [:ok this] :else (recur (inc this) (dec n)))))
(extend-protocol Down
  String (down [this n] (cond (away?) :ran-away (= n 0) [:ok this] :else (recur (str this "x") (dec n))))
  Boolean (down [this n] (cond (away?) :ran-away (= n 0) [:ok this] :else (recur (not this) (dec n)))))

;; loops a macro writes: their recurs are the loop's, whatever they count
(defmacro my-loop [b & body] `(loop ~b ~@body))
(defmacro counted [nm] `(reify Turns (~'go [this#] (loop [i# 0] (if (< i# 3) (recur (inc i#)) [~nm i#])))))
(defmacro counted-fn [nm] `(reify Pair (~'pair [this# n#] ((fn [a# b#] (if (= a# 0) [~nm b#] (recur (dec a#) (inc b#)))) n# 0))))
;; a macro that hands its tail on
(defmacro unless [c x y] `(if ~c ~y ~x))

(def shapes
  [;; the object left out
   ["reify" [:k [:k [2 1]]] (fn [] [(down (reified :k) 3) (down (reified :k) 2 [])])]
   ["deftype, a field" [:k [:k [2 1]]] (fn [] [(down (Typed. :k) 3) (down (Typed. :k) 2 [])])]
   ["defrecord, a field" [:k :k] (fn [] (down (->Recorded :k) 3))]
   ["deftype, the object after the turns" true (fn [] (let [s (Same. 1)] (identical? s (down s 3))))]
   ["reify, the object after the turns" true
    (fn [] (let [r (reify Down (down [this n] (cond (away?) :ran-away (= n 0) this :else (recur (dec n)))))] (identical? r (down r 3))))]
   ;; a method that captures a local and recurs
   ["captured local and recur" [:x 7] (fn [] ((fn [k j] (down (reify Down (down [this n] (cond (away?) :ran-away (= n 0) [k j] :else (recur (dec n))))) 3)) :x 7))]
   ["captured local in the recur" 11 (fn [] (let [s 2] (down (reify Down (down [this n] (cond (away?) :ran-away (> n 10) n :else (recur (+ n s))))) 5)))]
   ["captured loop local and recur" [[0 0] [1 0] [2 0]]
    (fn [] (loop [i 0 a []] (if (= i 3) a (recur (inc i) (conj a (down (reify Down (down [this n] (cond (away?) :ran-away (= n 0) [i n] :else (recur (dec n))))) 2))))))]
   ;; where the recur stands
   ["in a let, a when-let, a case" [:done 0]
    (fn [] (down (reify Down (down [this n] (if (away?) :ran-away (case n 0 [:done n] (let [m (dec n)] (when-let [q (if (>= m 0) m nil)] (recur q))))))) 3))]
   ["two recurs in one body" [:even 0]
    (fn [] (down (reify Down (down [this n] (cond (away?) :ran-away (= n 0) [:even n] (even? n) (recur (- n 2)) :else (recur (dec n))))) 5))]
   ["this given another value where the recur stands" true
    (fn [] (let [r (reify Down (down [this n] (cond (away?) :ran-away (= n 0) this :else (let [this 5] (recur (- n (- this 4)))))))] (identical? r (down r 3))))]
   ["parameters taken apart" [:ok 0 6]
    (fn [] (pair (reify Pair (pair [this [n acc]] (cond (away?) :ran-away (= n 0) [:ok n acc] :else (recur [(dec n) (+ acc n)])))) [3 0]))]
   ["parameters taken apart, by key" [:ok 0 6]
    (fn [] (pair (reify Pair (pair [this {:keys [n acc]}] (cond (away?) :ran-away (= n 0) [:ok n acc] :else (recur {:n (dec n) :acc (+ acc n)})))) {:n 3 :acc 0}))]
   ["no parameter but the object" [:turns 3] (fn [] (go (Bare. (atom 0))))]
   ["a mutable field" [10 :k] (fn [] (down (Counter. 0 :k) 4))]
   ["a parameter with a field's name" [0 [2 1]] (fn [] (down (Counter. 0 :k) 2 []))]
   ["another type on a later turn" "0!" (fn [] (down (reify Down (down [this n] (cond (away?) :ran-away (string? n) n (= n 0) (recur (str n "!")) :else (recur (dec n))))) 3))]
   ;; a recur that is not the method's
   ["a loop inside takes its own" [:ok 3 3]
    (fn [] (down (reify Down (down [this n] (loop [i n j 0] (cond (away?) :ran-away (= i 0) [:ok n j] :else (recur (dec i) (inc j)))))) 3))]
   ["a fn inside takes its own" [:ok 3]
    (fn [] (down (reify Down (down [this n] ((fn [m] (cond (away?) :ran-away (= m 0) [:ok 3] :else (recur (dec m)))) n))) 3))]
   ["a loop inside and the method's" [:ok 0 3]
    (fn [] (down (reify Down (down [this n] (let [j (loop [i 0] (if (or (away?) (= i 3)) i (recur (inc i))))] (cond (away?) :ran-away (= n 0) [:ok n j] :else (recur (dec n)))))) 2))]
   ["a macro's loop, one operand" [:a 3] (fn [] (go (reify Turns (go [this] (my-loop [n 0] (if (< n 3) (recur (inc n)) [:a n]))))))]
   ["a macro's loop, two operands" [:b 3]
    (fn [] (down (reify Down (down [this n] (my-loop [i n j 0] (if (= i 0) [:b j] (recur (dec i) (inc j)))))) 3))]
   ["a macro's loop, as many operands as the method takes" [:b 3 3]
    (fn [] (down (reify Down (down [this n] (my-loop [i 0] (if (= i n) [:b i n] (recur (inc i)))))) 3))]
   ["clojure.core/loop" [:c 3] (fn [] (go (reify Turns (go [this] (clojure.core/loop [n 0] (if (< n 3) (recur (inc n)) [:c n]))))))]
   ["a reify a macro writes, its loop" [:d 3] (fn [] (go (counted :d)))]
   ["a reify a macro writes, its fn" [:e 4] (fn [] (pair (counted-fn :e) 4))]
   ["the method's recur under a macro" [:f 0]
    (fn [] (down (reify Down (down [this n] (unless (= n 0) (if (away?) :ran-away (recur (dec n))) [:f n]))) 3))]
   ;; plain fns: the object is one of the parameters
   ["extend-type, the object given" [:ok 10] (fn [] (down 7 3))]
   ["extend-protocol, the object given" [[:ok "axxx"] [:ok false]] (fn [] [(down "a" 3) (down true 3)])]
   ["proxy, the object given" 42
    (fn [] (.compare (proxy [java.util.Comparator] [] (compare [a b] (cond (away?) :ran-away (= a 0) 42 :else (recur this (dec a) b)))) 3 4))]
   ["reify of a host interface" 42
    (fn [] (.compare (reify java.util.Comparator (compare [this a b] (cond (away?) 99 (= a 0) 42 :else (recur (dec a) b)))) 3 4))]
   ["defmethod" 4 (fn [] (many 1 3))]])

(deftest a-recur-in-a-method-leaves-the-object-out
  (doseq [[what want f] shapes] (is (= want (ran f)) what)))
