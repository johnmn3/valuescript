;; S1 (specs/eve-surface/IMPL-PLAN.md): the matrix's 55 routes over eve's PERSISTENT values — eve.map/hash-map and
;; eve.vec/eve-vec — each against the plain value. On the JVM each row reads MX-OK. Rows compare with = against the plain
;; answer. Runs through THE SESSION (eve defines macros).
;; eve's construction law (eve deftype_proto/alloc.cljc no-domain-context!, 2026-11-11): eve data is built inside a swap!
;; or an explicit domain context — at the top level `(em/hash-map …)` throws :no-domain-context on the JVM as here
;; (MEASURED, eve aac940b), so the two values are built under one: the process's own domain bound as the domain sio.
(ns mxp2.main (:require [eve.map :as em] [eve.vec :as ev] [eve.deftype-proto.data :as d] [eve.deftype-proto.alloc :as alloc]))
(def m {:a 1 :b 2}) (def h (binding [d/*domain-sio* (alloc/default-sio)] (em/hash-map :a 1 :b 2)))
(def v [1 2 3]) (def w (binding [d/*domain-sio* (alloc/default-sio)] (ev/eve-vec [1 2 3])))
(println "MXP-START" (some? h) (some? w))

(def rows
  [["count" #(count h) #(count m)] ["seq" #(seq h) #(seq m)] ["first" #(first h) #(first m)] ["rest" #(vec (rest h)) #(vec (rest m))]
   ["get" #(get h :a) #(get m :a)] ["get-nf" #(get h :z 9) #(get m :z 9)] ["kw-call" #(:a h) #(:a m)] ["kw-nf" #(:z h 9) #(:z m 9)]
   ["invoke" #(h :b) #(m :b)] ["invoke-nf" #(h :z 9) #(m :z 9)] ["contains?" #(contains? h :a) #(contains? m :a)] ["find" #(find h :a) #(find m :a)]
   ["assoc" #(assoc h :c 3) #(assoc m :c 3)] ["dissoc" #(dissoc h :a) #(dissoc m :a)]
   ["conj" #(conj h [:d 4]) #(conj m [:d 4])] ["empty" #(empty h) #(empty m)]
   ["=h" #(= h m) #(= m m)] ["=m" #(= m h) #(= m m)] ["hash" #(hash h) #(hash m)] ["meta" #(meta (with-meta h {:x 1})) #(identity {:x 1})]
   ["reduce" #(reduce (fn [a [_ x]] (+ a x)) 0 h) #(reduce (fn [a [_ x]] (+ a x)) 0 m)] ["into" #(into {} h) #(into {} m)]
   ["keys" #(sort (keys h)) #(sort (keys m))] ["vals" #(sort (vals h)) #(sort (vals m))] ["map?" #(map? h) #(map? m)] ["coll?" #(coll? h) #(coll? m)]
   ["counted?" #(counted? h) #(counted? m)] ["seqable?" #(seqable? h) #(seqable? m)] ["associative?" #(associative? h) #(associative? m)] ["ifn?" #(ifn? h) #(ifn? m)]
   ["empty?" #(empty? h) #(empty? m)] ["select-keys" #(select-keys h [:a]) #(select-keys m [:a])] ["merge" #(merge {} h) #(merge {} m)]
   ["update" #(update h :a inc) #(update m :a inc)] ["get-in" #(get-in {:x h} [:x :a]) #(get-in {:x m} [:x :a])]
   ["sort-by" #(sort-by key h) #(sort-by key m)] ["reduce-kv" #(reduce-kv (fn [a _ x] (+ a x)) 0 h) #(reduce-kv (fn [a _ x] (+ a x)) 0 m)]
   ["v-count" #(count w) #(count v)] ["v-nth" #(nth w 1) #(nth v 1)] ["v-nth-nf" #(nth w 9 :nf) #(nth v 9 :nf)] ["v-get" #(get w 0) #(get v 0)]
   ["v-invoke" #(w 2) #(v 2)] ["v-seq" #(seq w) #(seq v)] ["v-first" #(first w) #(first v)] ["v-peek" #(peek w) #(peek v)] ["v-pop" #(pop w) #(pop v)]
   ["v-conj" #(conj w 4) #(conj v 4)] ["v-=" #(= w v) #(= v v)] ["v-sequential?" #(sequential? w) #(sequential? v)]
   ["v-vector?" #(vector? w) #(vector? v)] ["v-reduce" #(reduce + w) #(reduce + v)] ["v-into" #(into [] w) #(into [] v)] ["v-mapv" #(mapv inc w) #(mapv inc v)]
   ["v-last" #(last w) #(last v)] ["v-destructure" #(let [[a b] w] [a b]) #(let [[a b] v] [a b])]])
(defn run [f] (try [:ok (f)] (catch Throwable e [:throw (.getMessage e)])))
(doseq [[nm got want] rows]
  (let [g (run got) x (run want)]
    (println (if (= g x) "MX-OK " "MX-BAD") nm (if (= g x) "" (str (pr-str g) " want " (pr-str x))))))
