(ns one-read-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ONE READ, EACH CHECK ONCE (program_runtime.vs $get_open, $pm_get_door, $pm_nth_door, $rt_rec_kw_get, 2026-12-25): the
;; plain map, vector and record reads answer in one body and hand every other shape to the doors' old bodies. These read
;; every shape of both kinds through the compiled call sites and hold each answer to one worked out without a read door:
;; the pairs a map was built from, the index a vector's element was made from.

(defn- g [m k] (get m k))
(defn- g3 [m k d] (get m k d))
(defn- kb [m] (:b m))
(defn- n2 [v i] (nth v i))
(defn- caught [thunk] (try (do (thunk) :returned) (catch :default _ :threw)))

(defn- kw-of [n] (keyword (apply str "k" (repeat (dec n) "x"))))   ;; a keyword of n letters

(deftest a-keyword-of-every-length
  ;; the key's bytes are its ':' and its name: 15 bytes is the last length read in place, 16 on goes to the old body
  (doseq [n (range 1 24)]
    (let [k (kw-of n) other (keyword (str (name k) "y")) m {k n :zz 0}]
      (is (= n (g m k)) (str "length " n))
      (is (nil? (g m other)) (str "one longer than " n))
      (is (= :no (g3 m other :no)))
      (is (= n (g m (keyword (name k)))) "the same text, made again"))))

(deftest the-key-kept-from-the-last-read-is-told-by-its-bytes
  ;; the same length, one letter different, in every place: the scratch's key must not answer for the next one
  (doseq [n [1 2 7 8 9 13 14]]
    (doseq [p (range n)]
      (let [cs (vec (repeat n "a")) a (keyword (apply str cs)) b (keyword (apply str (assoc cs p "b"))) m {a 1 b 2}]
        (is (= [1 2 1 2] [(g m a) (g m b) (g m a) (g m b)]) (str n "/" p))
        (is (nil? (g {a 1} b)))))))

(deftest maps-of-every-size
  (doseq [size [0 1 2 8 9 31 32 33 200 1000 5000]]
    (let [im (into {} (map (fn [i] [i (* 3 i)]) (range size)))
          km (into {} (map (fn [i] [(keyword (str "a" i)) i]) (range size)))]
      (is (every? (fn [i] (= (* 3 i) (g im i))) (range size)) (str "integers " size))
      (is (every? (fn [i] (= i (g km (keyword (str "a" i))))) (range size)) (str "keywords " size))
      (is (nil? (g im size)))
      (is (nil? (g im -1)))
      (is (= :no (g3 im 70000 :no)))
      (is (= :no (g3 km :absent :no))))))

(deftest integers-of-every-width
  (let [ks [1 0 -1 65535 65536 65537 -65536 2147483647 -2147483648 4294967296 -9007199254740991]
        m (into {} (map-indexed (fn [i k] [k (str i)]) ks))]
    (dotimes [i (count ks)] (is (= (str i) (g m (nth ks i))) (str (nth ks i))))
    (is (= [nil 7] [(g {:a 7} 1) (g {1 7} 1)]) "a keyword's key then a number's")))

(deftest values-the-fast-read-leaves-or-answers
  (is (nil? (g {:b nil} :b)))
  (is (nil? (g3 {:b nil} :b :no)) "a nil value is found")
  (is (= false (g {:b false} :b)))
  (is (= 0 (g {:b 0} :b)))
  (is (= "" (g {:b ""} :b)))
  (is (= {:c 1} (g {:b {:c 1}} :b)))
  (is (= [nil 1.5 \c :k] [(kb {}) (kb {:b 1.5}) (kb {:b \c}) (kb {:b :k})])))

(deftest receivers-that-are-no-plain-map
  (is (nil? (g nil :b)))
  (is (nil? (g 5 :b)))
  (is (nil? (g :b :b)))
  (is (= :b (g #{:a :b} :b)))
  (is (= 7 (g #{7} 7)))
  (is (= 2 (g (sorted-map :a 1 :b 2) :b)))
  (is (= 2 (g (sorted-map 1 1 5 2) 5)))
  (is (= 2 (g (with-meta {:b 2} {:m 1}) :b)))
  (is (= 2 (g (transient {:b 2}) :b)))
  (is (= :y (g [:x :y] 1)))
  (is (= \b (g "abc" 1)))
  (is (= 9 (g {:x/b 9 :b 1} :x/b)))
  (is (= 4 (g {"b" 4 :b 1} "b")))
  (is (= 4 (g {[1 2] 4} [1 2])))
  (is (= 3 (kb @(atom {:a 1 :b 3})))))

(defrecord R [a b])
(defrecord Names [ab ac abc a-b])

(deftest records
  (let [r (R. 5 2)]
    (is (= [5 2] [(:a r) (kb r)]))
    (is (= 5 (g r :a)))
    (is (nil? (g r :c)))
    (is (= :no (g3 r :c :no)))
    (is (nil? (g r :x/a)) "a qualified keyword names no field")
    (is (nil? (g r 1)))
    (is (= 8 (:c (assoc r :c 8))) "a key past the fields")
    (is (= 9 (:a (assoc r :a 9))))
    (is (= [nil false 0 70000 -3 1.5 "s"] (mapv (fn [v] (:a (R. v 1))) [nil false 0 70000 -3 1.5 "s"])))
    (is (nil? (g3 (R. nil 1) :a :no)) "a nil field is found")
    (is (= [1 2 3 4] ((juxt :ab :ac :abc :a-b) (Names. 1 2 3 4))) "names of one length, one a prefix of another")
    (is (nil? (g (Names. 1 2 3 4) :a/b)) "as long as abc, with a slash")))

(deftest vectors-of-every-size
  (doseq [n [1 2 31 32 33 64 65 1024 1055 1056 1057 1088 1089 33000]]
    (let [v (vec (map (fn [i] (* 7 i)) (range n)))]
      (is (every? (fn [i] (= (* 7 i) (n2 v i))) (range n)) (str n))
      (is (= :threw (caught (fn [] (n2 v n)))))
      (is (= :threw (caught (fn [] (n2 v -1))))))))

(deftest vectors-other-shapes
  (is (nil? (n2 [1 nil 3] 1)))
  (is (= [false "x" 70001] (mapv (fn [i] (n2 [0 false "x" 70001] i)) [1 2 3])))
  (is (= 5 (n2 (subvec [3 4 5 6] 1) 1)))
  (is (= :b (n2 (pop [:a :b :c]) 1)))
  (is (= 9 (n2 (assoc (vec (range 100)) 50 9) 50)))
  (is (= 66000 (n2 (vec (range 66005)) 66000)) "an index past 16 bits")
  (is (= [2 2 \b nil] [(n2 '(1 2) 1) (n2 (range 5) 2) (n2 "abc" 1) (n2 nil 1)]))
  (is (= 3 (n2 (into [] (range 4)) 3.0))))

(defmulti area :shape)
(defmethod area :sq [m] (:side m))
(defmethod area :default [_] :none)
(defmulti kind (fn [x] (:kind x)))
(defmethod kind :a [_] 1)
(defmethod kind nil [_] :nil)
(defrecord Sq [shape side])

(deftest multimethods-dispatch-through-the-same-read
  (is (= [4 :none :none] [(area {:shape :sq :side 4}) (area {:shape :tri}) (area {})]))
  (is (= 6 (area (Sq. :sq 6))) "a record")
  (is (= 4 (area (sorted-map :shape :sq :side 4))) "a sorted map")
  (is (= [1 :nil :nil] [(kind {:kind :a}) (kind {}) (kind nil)])))
