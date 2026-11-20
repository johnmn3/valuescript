(ns mx.main)
(declare ->H ->V)
(deftype H [m mm]
  clojure.lang.IPersistentMap
  (assoc [_ k v] (H. (assoc m k v) mm))
  (assocEx [_ k v] (H. (assoc m k v) mm))
  (without [_ k] (H. (dissoc m k) mm))
  clojure.lang.Associative
  (containsKey [_ k] (contains? m k))
  (entryAt [_ k] (find m k))
  clojure.lang.ILookup
  (valAt [_ k] (get m k))
  (valAt [_ k nf] (get m k nf))
  clojure.lang.Counted
  (count [_] (count m))
  clojure.lang.Seqable
  (seq [_] (seq m))
  clojure.lang.IPersistentCollection
  (cons [_ o] (H. (conj m o) mm))
  (empty [_] (H. {} mm))
  (equiv [_ o] (= m (if (instance? mx.main.H o) (.-m o) o)))
  clojure.lang.IFn
  (invoke [_ k] (get m k))
  (invoke [_ k nf] (get m k nf))
  clojure.lang.IObj
  (meta [_] mm)
  (withMeta [_ x] (H. m x))
  clojure.lang.IHashEq
  (hasheq [_] (hash m))
  clojure.lang.IReduceInit
  (reduce [_ f init] (reduce f init m))
  clojure.lang.MapEquivalence)
(deftype V [v]
  clojure.lang.Indexed
  (nth [_ i] (nth v i))
  (nth [_ i nf] (nth v i nf))
  clojure.lang.Counted
  (count [_] (count v))
  clojure.lang.Seqable
  (seq [_] (seq v))
  clojure.lang.ILookup
  (valAt [_ k] (get v k))
  (valAt [_ k nf] (get v k nf))
  clojure.lang.IPersistentCollection
  (cons [_ o] (V. (conj v o)))
  (empty [_] (V. []))
  (equiv [_ o] (= v (if (instance? mx.main.V o) (.-v o) o)))
  clojure.lang.IPersistentStack
  (peek [_] (peek v))
  (pop [_] (V. (pop v)))
  clojure.lang.IFn
  (invoke [_ i] (nth v i))
  clojure.lang.Sequential)
;; un after the deftypes, so (.-m x) / (.-v x) compile as field reads (before them a field name is no field: (.-m x)
;; lowered to (get x :m), the type's valAt, nil on both sides of a row — assoc / dissoc / conj / empty read OK vacuously)
(defn un [x] (cond (instance? mx.main.H x) [:H (.-m x)] (instance? mx.main.V x) [:V (.-v x)] :else x))
(def m {:a 1 :b 2}) (def h (H. m nil))
(def v [1 2 3]) (def w (V. v))
(def rows
  [["v-seq" #(seq w) #(seq v)]
   ["v-first" #(first w) #(first v)]
   ["v-peek" #(peek w) #(peek v)]
   ["v-pop" #(un (pop w)) #(un (V. (pop v)))]
   ["v-conj" #(un (conj w 4)) #(un (V. (conj v 4)))]
   ["v-=" #(= w v) #(= v v)]
   ["v-sequential?" #(sequential? w) #(sequential? v)]
   ["v-vector?" #(vector? w) #(identity false)]
   ["v-reduce" #(reduce + w) #(reduce + v)]
   ["v-into" #(into [] w) #(into [] v)]
   ["v-mapv" #(mapv inc w) #(mapv inc v)]
   ["v-last" #(last w) #(last v)]
   ["v-destructure" #(let [[a b] w] [a b]) #(let [[a b] v] [a b])]])
(defn run [f] (try [:ok (f)] (catch Throwable e [:throw (.getMessage e)])))
(doseq [[nm got want] rows]
  (let [g (run got) x (run want)]
    (println (if (= g x) "MX-OK " "MX-BAD") nm (if (= g x) "" (str (pr-str g) " want " (pr-str x))))))
