(ns flateq2)
(deftype P [^:int32 x ^:int32 y])
(deftype Q [a b])
(deftype F [^:float64 d])
(defn show [label v] (println "EQ2" label "=>" (pr-str v)))
;; identity and plain equality
(let [p (P. 1 2)]
  (show "(= p p)" (= p p))
  (show "(identical? p p)" (identical? p p)))
(show "(= (P. 1 2) (P. 1 2))" (= (P. 1 2) (P. 1 2)))
(show "(= (P. 1 2) (P. 1 3))" (= (P. 1 2) (P. 1 3)))
;; hash of an instance
(let [p (P. 1 2)]
  (show "(= (hash p) (hash p))" (= (hash p) (hash p))))
(show "(= (hash (P. 1 2)) (hash (P. 1 2)))" (= (hash (P. 1 2)) (hash (P. 1 2))))
(show "(= (hash (P. 1 2)) (hash (P. 1 3)))" (= (hash (P. 1 2)) (hash (P. 1 3))))
(show "(= (hash [(P. 1 2)]) (hash [(P. 1 3)]))" (= (hash [(P. 1 2)]) (hash [(P. 1 3)])))
(show "(= (hash {:k (P. 1 2)}) (hash {:k (P. 1 3)}))" (= (hash {:k (P. 1 2)}) (hash {:k (P. 1 3)})))
;; an instance as a map key and a set member
(show "(get {(P. 1 2) :hit} (P. 1 2))" (get {(P. 1 2) :hit} (P. 1 2)))
(show "(get {(P. 1 2) :hit} (P. 1 3))" (get {(P. 1 2) :hit} (P. 1 3)))
(let [p (P. 1 2)] (show "(get {p :hit} p)" (get {p :hit} p)))
(show "(contains? #{(P. 1 2)} (P. 1 2))" (contains? #{(P. 1 2)} (P. 1 2)))
(show "(contains? #{(P. 1 2)} (P. 1 3))" (contains? #{(P. 1 2)} (P. 1 3)))
(show "(count (conj #{(P. 1 2)} (P. 1 2)))" (count (conj #{(P. 1 2)} (P. 1 2))))
(show "(count (conj #{(P. 1 2)} (P. 1 3)))" (count (conj #{(P. 1 2)} (P. 1 3))))
;; a holder of an instance as a key and a member
(show "(get {[(P. 1 2)] :hit} [(P. 1 3)])" (get {[(P. 1 2)] :hit} [(P. 1 3)]))
(show "(get {[(P. 1 2)] :hit} [(P. 1 2)])" (get {[(P. 1 2)] :hit} [(P. 1 2)]))
(show "(get {{:k (P. 1 2)} :hit} {:k (P. 1 3)})" (get {{:k (P. 1 2)} :hit} {:k (P. 1 3)}))
(show "(count (assoc {[(P. 1 2)] :a} [(P. 1 3)] :b))" (count (assoc {[(P. 1 2)] :a} [(P. 1 3)] :b)))
(show "(count (conj #{[(P. 1 2)]} [(P. 1 3)]))" (count (conj #{[(P. 1 2)]} [(P. 1 3)])))
(show "(contains? #{[(P. 1 2)]} [(P. 7 7)])" (contains? #{[(P. 1 2)]} [(P. 7 7)]))
;; the key read back: which instance does `keys` answer
(let [m (assoc {[(P. 5 6)] :a} :other 1)
      k (first (filter vector? (keys {[(P. 8 9)] :b})))]
  (show "(.-x (first k)) of the key of {[(P. 8 9)] :b} (expect 8)" (.-x (first k))))
;; distinct / frequencies / group-by
(show "(count (distinct [(P. 1 2) (P. 1 2) (P. 1 3)]))" (count (distinct [(P. 1 2) (P. 1 2) (P. 1 3)])))
(show "(count (distinct [[(P. 1 2)] [(P. 1 3)]]))" (count (distinct [[(P. 1 2)] [(P. 1 3)]])))
(show "(count (frequencies [[(P. 1 2)] [(P. 1 3)] [(P. 4 4)]]))" (count (frequencies [[(P. 1 2)] [(P. 1 3)] [(P. 4 4)]])))
;; reference fields
(show "(= (Q. 1 \"s\") (Q. 1 \"s\"))" (= (Q. 1 "s") (Q. 1 "s")))
(show "(= [(Q. \"s\" [1 2])] [(Q. \"s\" [1 2])])" (= [(Q. "s" [1 2])] [(Q. "s" [1 2])]))
(show "(= [(Q. \"s\" [1 2])] [(Q. \"t\" [1 2])])" (= [(Q. "s" [1 2])] [(Q. "t" [1 2])]))
(show "(get {[(Q. 1 \"s\")] :hit} [(Q. 1 \"t\")])" (get {[(Q. 1 "s")] :hit} [(Q. 1 "t")]))
(show "(get {[(Q. (P. 1 2) nil)] :hit} [(Q. (P. 9 9) nil)])" (get {[(Q. (P. 1 2) nil)] :hit} [(Q. (P. 9 9) nil)]))
(show "(= (hash [(Q. 1 \"s\")]) (hash [(Q. 1 \"t\")]))" (= (hash [(Q. 1 "s")]) (hash [(Q. 1 "t")])))
;; two types, one field list
(deftype P2 [^:int32 x ^:int32 y])
(show "(= [(P. 1 2)] [(P2. 1 2)])" (= [(P. 1 2)] [(P2. 1 2)]))
(show "(get {[(P. 1 2)] :hit} [(P2. 1 2)])" (get {[(P. 1 2)] :hit} [(P2. 1 2)]))
;; float fields
(show "(= (F. 0.0) (F. -0.0))" (= (F. 0.0) (F. -0.0)))
(show "(get {[(F. 1.5)] :hit} [(F. 2.5)])" (get {[(F. 1.5)] :hit} [(F. 2.5)]))
(println "EQ2 done")
