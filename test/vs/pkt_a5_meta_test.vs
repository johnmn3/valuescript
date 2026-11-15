(ns pkt-a5-meta-test
  "UP1 A5 — Clojure's Vars and metadata (2026-10-04: meta, docstrings, arglists, ^:dynamic all work as
   in Clojure). Slice 2, metadata on values: with-meta answers a value equal to x that carries the map and never
   changes x (x itself when its metadata already is the map); meta reads it back; vary-meta applies a fn to it; the
   persistent writes carry it (conj, assoc, dissoc, disj, pop, empty, into, select-keys); vec, subvec, seq and a
   transient drop it; equality, hash and a key ignore it; a value that cannot carry it throws. Before slice 2 with-meta
   wrote a side table keyed by the value's text or address and answered x itself — the map leaked onto x and onto
   every equal symbol — and no write carried it."
  (:require [clojure.test :refer [deftest is testing]]))

(def m1 {:k 1})

(deftest with-meta-on-collections
  (testing "each collection kind carries its map"
    (is (= m1 (meta (with-meta [1 2] m1))))
    (is (= m1 (meta (with-meta {:a 1} m1))))
    (is (= m1 (meta (with-meta #{1} m1))))
    (is (= m1 (meta (with-meta '(1 2) m1))))
    (is (= m1 (meta (with-meta (list 1 2) m1))))
    (is (= m1 (meta (with-meta [] m1))))
    (is (= m1 (meta (with-meta {} m1))))
    (is (= m1 (meta (with-meta () m1))))
    (is (= m1 (meta (with-meta (sorted-map 2 :b 1 :a) m1))))
    (is (= m1 (meta (with-meta (sorted-set 3 1 2) m1)))))
  (testing "the value is otherwise the same"
    (is (= [1 2] (with-meta [1 2] m1)))
    (is (= {:a 1} (with-meta {:a 1} m1)))
    (is (= '(1 2) (with-meta (list 1 2) m1)))
    (is (vector? (with-meta [1 2] m1)))
    (is (list? (with-meta (list 1 2) m1)))
    (is (= [1 :a 2 :b] (vec (mapcat identity (with-meta (sorted-map 2 :b 1 :a) m1)))))
    (is (= (hash [1 2]) (hash (with-meta [1 2] m1))))
    (is (= 7 (get {(with-meta [1 2] m1) 7} [1 2]))))
  (testing "nil when none"
    (is (nil? (meta [1 2])))
    (is (nil? (meta {})))
    (is (nil? (meta 5)))
    (is (nil? (meta "s")))
    (is (nil? (meta :k)))
    (is (nil? (meta nil)))))

(deftest with-meta-never-changes-its-operand
  (let [v [1 2]
        w (with-meta v m1)]
    (is (nil? (meta v)))
    (is (not (identical? v w))))
  (let [l (list 1 2)]
    (with-meta l m1)
    (is (nil? (meta l))))
  (let [s 'sym]
    (with-meta s m1)
    (is (nil? (meta s)))
    (is (nil? (meta 'sym)))))

(deftest the-identity-shortcut
  (let [v (with-meta [1] m1)]
    (is (identical? v (with-meta v (meta v))) "the same map: the same value")
    (is (not (identical? v (with-meta v {:k 1}))) "an equal map that is another one: a new value")
    (is (not (identical? v (with-meta v nil))) "stripping real metadata: a new value")
    (is (nil? (meta (with-meta v nil)))))
  (let [w [1]]
    (is (identical? w (with-meta w nil)) "no metadata to strip: the value itself")))

(deftest with-meta-on-symbols-fns-and-seqs
  (testing "a symbol"
    (let [s (with-meta 'x {:tag 'String})]
      (is (= {:tag 'String} (meta s)))
      (is (= 'x s))
      (is (symbol? s))
      (is (nil? (meta (with-meta s nil))))))
  (testing "a fn"
    (let [f (with-meta inc {:doc "up"})
          g (with-meta (fn [a] (* 2 a)) m1)]
      (is (= {:doc "up"} (meta f)))
      (is (= 2 (f 1)))
      (is (= m1 (meta g)))
      (is (= 6 (g 3)))
      (is (fn? g))
      (is (nil? (meta inc)))))
  (testing "a lazy seq is realized into a seq that carries it"
    (let [s (with-meta (map inc [1 2]) m1)]
      (is (= m1 (meta s)))
      (is (= '(2 3) s)))))

(deftest a-value-that-cannot-carry-metadata-throws
  (is (= :threw (try (with-meta 5 {}) :no (catch :default e :threw))))
  (is (= :threw (try (with-meta "s" {}) :no (catch :default e :threw))))
  (is (= :threw (try (with-meta :k {}) :no (catch :default e :threw))))
  (is (= :threw (try (with-meta nil {}) :no (catch :default e :threw))))
  (is (= :threw (try (with-meta (atom 1) {}) :no (catch :default e :threw)))))

(deftest vary-meta-applies-a-fn-to-the-map
  (is (= {:k 1 :j 2} (meta (vary-meta (with-meta [1] m1) assoc :j 2))))
  (is (= {:j 2} (meta (vary-meta [1] assoc :j 2))))
  (is (= {:k 2} (meta (vary-meta (with-meta [1] m1) update :k inc))))
  (is (= {:k 1 :a 1 :b 2} (meta (vary-meta (with-meta {} m1) assoc :a 1 :b 2)))))

(deftest the-persistent-writes-carry-it
  (let [v (with-meta [1 2] m1)
        m (with-meta {:a 1 :b 2} m1)
        s (with-meta #{1 2} m1)
        l (with-meta (list 1 2) m1)]
    (testing "conj"
      (is (= m1 (meta (conj v 3))))
      (is (= m1 (meta (conj m [:c 3]))))
      (is (= m1 (meta (conj s 3))))
      (is (= m1 (meta (conj l 0))))
      (is (= '(0 1 2) (conj l 0)))
      (is (identical? (meta v) (meta (conj v 3))) "a carry shares the map"))
    (testing "assoc, update, assoc-in, merge"
      (is (= m1 (meta (assoc m :c 3))))
      (is (= m1 (meta (assoc v 0 9))))
      (is (= m1 (meta (assoc v 2 9))))
      (is (= m1 (meta (update m :a inc))))
      (is (= m1 (meta (assoc-in m [:z :y] 1))))
      (is (= m1 (meta (merge m {:c 3})))))
    (testing "dissoc and disj, to empty too"
      (is (= m1 (meta (dissoc m :a))))
      (is (= m1 (meta (dissoc (with-meta {:a 1} m1) :a))))
      (is (= m1 (meta (disj s 1))))
      (is (= m1 (meta (disj (with-meta #{1} m1) 1)))))
    (testing "pop"
      (is (= m1 (meta (pop v))))
      (is (= m1 (meta (pop (with-meta [1] m1)))))
      (is (= m1 (meta (pop (with-meta (list 1) m1)))))
      (is (= () (pop (with-meta (list 1) m1)))))
    (testing "empty"
      (is (= m1 (meta (empty v))))
      (is (= m1 (meta (empty m))))
      (is (= m1 (meta (empty s))))
      (is (= m1 (meta (empty l))))
      (is (= [] (empty v))))
    (testing "into and select-keys"
      (is (= m1 (meta (into v [3 4]))))
      (is (= [1 2 3 4] (into v [3 4])))
      (is (nil? (meta (into [] v))) "into carries only the target's map")
      (is (= m1 (meta (into m {:c 3}))))
      (is (= m1 (meta (select-keys m [:a])))))
    (testing "a sorted map keeps it"
      (is (= m1 (meta (assoc (with-meta (sorted-map 1 :a) m1) 2 :b)))))))

(deftest the-reads-and-rebuilds-drop-it
  (let [v (with-meta [1 2 3] m1)]
    (is (nil? (meta (vec v))) "vec of a vector: the vector without its map")
    (is (= [1 2 3] (vec v)))
    (is (nil? (meta (subvec v 0 3))) "subvec of the full range")
    (is (nil? (meta (subvec v 1))))
    (is (nil? (meta (seq v))))
    (is (nil? (meta (rest v))))
    (is (nil? (meta (persistent! (transient (with-meta {:a 1} m1))))))
    (is (nil? (meta (set (with-meta #{1} m1)))))
    (is (nil? (meta (mapv inc v))))))

(deftest a-cons-carries-none-through-conj
  (testing "conj onto a Cons — cons onto a collection, a seq given a map — is a Cons without the map (Cons.cons);
            onto a list, cons onto nil among them, it carries the map (PersistentList.cons)"
    (is (= m1 (meta (with-meta (cons 1 [2]) m1))))
    (is (nil? (meta (conj (with-meta (cons 1 [2]) m1) 0))))
    (is (nil? (meta (conj (with-meta (lazy-seq [1]) m1) 0))))
    (is (nil? (meta (conj (with-meta (map inc [1 2]) m1) 0))))
    (is (nil? (meta (into (with-meta (cons 1 [2]) m1) [3]))))
    (is (nil? (meta (conj (with-meta (conj (cons 1 [2]) 5) m1) 0))) "a Cons's conj is a Cons")
    (is (= m1 (meta (conj (with-meta (cons 1 nil) m1) 0))))
    (is (= m1 (meta (conj (with-meta (list 1 2) m1) 0))))
    (is (= m1 (meta (into (with-meta (list 1) m1) [2]))))
    (is (nil? (meta (empty (with-meta (cons 1 [2]) m1)))) "a Cons's empty is the empty list")
    (is (= '(0 1 2) (conj (with-meta (cons 1 [2]) m1) 0)))
    (is (= (cons 1 [2]) (with-meta (cons 1 [2]) m1)))
    (is (nil? (meta (cons 1 [2]))))
    (is (nil? (meta (with-meta (with-meta (cons 1 [2]) m1) nil))))))

(def store (atom (with-meta [] {:log true})))

(deftest an-atom-keeps-the-map-through-its-writes
  (dotimes [i 3000] (swap! store conj i))
  (is (= {:log true} (meta @store)))
  (is (= 3000 (count @store)))
  (is (= 2999 (peek @store))))

;; the A5 residue (2026-10-06): (atom x :meta m :validator f), clojure.core/atom's options. MEASURED before: both
;; tripped at run (no such arity)
(deftest an-atoms-options-carry-its-metadata
  (let [a (atom 1 :meta {:m 1} :validator pos?)]
    (is (= {:m 1} (meta a)))
    (is (= 1 @a))
    (is (= :threw (try (reset! a -1) (catch :default e :threw))) "the validator is in force")
    (is (= 1 @a)))
  (is (nil? (meta (atom nil :meta nil))))
  (let [a (atom 1 :meta {:x 1})]
    (is (= {:x 1 :y 2} (alter-meta! a assoc :y 2)))
    (is (= {:x 1 :y 2} (meta a))))
  (is (= :threw (try (atom 0 :validator pos?) (catch :default e :threw))) "the initial value is validated"))
