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
  [["count" #(count h) #(count m)] ["seq" #(seq h) #(seq m)] ["first" #(first h) #(first m)] ["rest" #(vec (rest h)) #(vec (rest m))]
   ["get" #(get h :a) #(get m :a)] ["get-nf" #(get h :z 9) #(get m :z 9)] ["kw-call" #(:a h) #(:a m)] ["kw-nf" #(:z h 9) #(:z m 9)]
   ["invoke" #(h :b) #(m :b)] ["invoke-nf" #(h :z 9) #(m :z 9)] ["contains?" #(contains? h :a) #(contains? m :a)] ["find" #(find h :a) #(find m :a)]
   ["assoc" #(un (assoc h :c 3)) #(un (H. (assoc m :c 3) nil))] ["dissoc" #(un (dissoc h :a)) #(un (H. (dissoc m :a) nil))]
   ["conj" #(un (conj h [:d 4])) #(un (H. (conj m [:d 4]) nil))] ["empty" #(un (empty h)) #(un (H. {} nil))]
   ["=h" #(= h m) #(= m m)] ["=m" #(= m h) #(= m m)] ["hash" #(hash h) #(hash m)] ["meta" #(meta (with-meta h {:x 1})) #(identity {:x 1})]
   ["reduce" #(reduce (fn [a [_ x]] (+ a x)) 0 h) #(reduce (fn [a [_ x]] (+ a x)) 0 m)] ["into" #(into {} h) #(into {} m)]
   ["keys" #(sort (keys h)) #(sort (keys m))] ["vals" #(sort (vals h)) #(sort (vals m))] ["map?" #(map? h) #(map? m)] ["coll?" #(coll? h) #(coll? m)]
   ["counted?" #(counted? h) #(counted? m)] ["seqable?" #(seqable? h) #(seqable? m)] ["associative?" #(associative? h) #(associative? m)] ["ifn?" #(ifn? h) #(ifn? m)]
   ["empty?" #(empty? h) #(empty? m)] ["select-keys" #(select-keys h [:a]) #(select-keys m [:a])] ["merge" #(merge {} h) #(merge {} m)]
   ["update" #(un (update h :a inc)) #(un (H. (update m :a inc) nil))] ["get-in" #(get-in {:x h} [:x :a]) #(get-in {:x m} [:x :a])]
   ["sort-by" #(sort-by key h) #(sort-by key m)] ["reduce-kv" #(reduce-kv (fn [a _ x] (+ a x)) 0 h) #(reduce-kv (fn [a _ x] (+ a x)) 0 m)]
   ["v-count" #(count w) #(count v)] ["v-nth" #(nth w 1) #(nth v 1)] ["v-nth-nf" #(nth w 9 :nf) #(nth v 9 :nf)] ["v-get" #(get w 0) #(get v 0)]
   ["v-invoke" #(w 2) #(v 2)] ["v-seq" #(seq w) #(seq v)] ["v-first" #(first w) #(first v)] ["v-peek" #(peek w) #(peek v)] ["v-pop" #(un (pop w)) #(un (V. (pop v)))]
   ["v-conj" #(un (conj w 4)) #(un (V. (conj v 4)))] ["v-=" #(= w v) #(= v v)] ["v-sequential?" #(sequential? w) #(sequential? v)]
   ["v-vector?" #(vector? w) #(identity false)] ["v-reduce" #(reduce + w) #(reduce + v)] ["v-into" #(into [] w) #(into [] v)] ["v-mapv" #(mapv inc w) #(mapv inc v)]
   ["v-last" #(last w) #(last v)] ["v-destructure" #(let [[a b] w] [a b]) #(let [[a b] v] [a b])]])
(defn run [f] (try [:ok (f)] (catch Throwable e [:throw (.getMessage e)])))
(doseq [[nm got want] rows]
  (let [g (run got) x (run want)]
    (println (if (= g x) "MX-OK " "MX-BAD") nm (if (= g x) "" (str (pr-str g) " want " (pr-str x))))))
