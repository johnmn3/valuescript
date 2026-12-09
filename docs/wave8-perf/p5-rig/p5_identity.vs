;; p5_identity — wave-8 P5 (seal at the crossing): nothing that depends on identity may move. Run on the shipped pair
;; (every collection sealed where it is built) and on the P5 pair (sealed on demand); the two outputs must be
;; byte-identical. Each line is a value's 32-byte image as a parent's slot carries it (vs.core/rt-child-image — which
;; seals a pending block first), its `hash`, and the `=` answers that cross representations, build orders and the
;; transient. Then an atom's swap!/deref and compare-and-set! on equal-but-rebuilt roots.
;;   VS_ENGINE=wasmtime VS_WORKERS=1 VS_MESH_RUN_CACHE_SKIP=1 [VALUESCRIPT_PATH=… VALUESCRIPT_CORE_PATH=…] \
;;     bin/vs run bench/perfc/p5_identity.vs
(ns perfc.p5-identity
  (:require [vs.base.bin :as bytes]))

(defn img [v]
  (let [k (vs.core/rt-child-image v)
        s (vs.core/rt-block-text-bin (+ (vs.core/rt-addr k) (vs.core/rt-extcid-sha-off)) (vs.core/rt-extcid-sha-size))]
    (vs.core/rt-kstat-free k)
    (bytes/hex s)))

(defn line [nm v] (println "IMG" nm (img v) "hash" (hash v)))

(def m-assoc (loop [i 0 m {}] (if (< i 1000) (recur (inc i) (assoc m (rem (* i 7) 1000) i)) m)))
(def m-into (into {} (map (fn [i] [i (some (fn [j] (when (= (rem (* j 7) 1000) i) j)) (range 1000))]) (range 1000))))
(def m-rev (reduce (fn [m i] (assoc m i (get m-assoc i))) {} (reverse (range 1000))))
(def m-trans (persistent! (reduce (fn [t i] (assoc! t i (get m-assoc i))) (transient {}) (range 1000))))
(def v-conj (loop [i 0 v []] (if (< i 2000) (recur (inc i) (conj v i)) v)))
(def v-vec (vec (range 2000)))
(def v-assoc (reduce (fn [v i] (assoc v i i)) (vec (repeat 2000 0)) (range 2000)))
(def l-list (apply list (range 100)))
(def nested {:a [1 2 {:b #{1 2 3}}] :c '(4 5) "s" {:k :v} [1 2] {1 2}})
(def nested2 (assoc (dissoc nested :a) :a [1 2 {:b (conj #{1 2} 3)}]))
(defrecord R [a b])

(line "m-assoc" m-assoc)
(line "m-into" m-into)
(line "m-rev" m-rev)
(line "m-trans" m-trans)
(line "v-conj" v-conj)
(line "v-vec" v-vec)
(line "v-assoc" v-assoc)
(line "l-list" l-list)
(line "nested" nested)
(line "nested2" nested2)
(line "empty-map" {})
(line "empty-vec" [])
(line "map2" {:a 1 :b 2})
(line "vec2" [1 2])
(line "rec" (->R 1 2))
(line "set" (set (range 300)))
(line "map-of-maps" (into {} (map (fn [i] [{:k i} [i]]) (range 200))))
(println "EQ" (= m-assoc m-into) (= m-assoc m-rev) (= m-assoc m-trans) (= v-conj v-vec) (= v-vec v-assoc)
         (= nested nested2) (= l-list (seq (range 100))) (= (vec l-list) (range 100)) (= #{1 2 3} {1 1}) (= {} #{}))
(println "KEY" (get {m-assoc :hit} m-trans) (get {v-conj :hit} (vec (range 2000))) (get {(subvec v-vec 50 90) :hit} (vec (range 50 90))))
(println "HASHEQ" (= (hash m-assoc) (hash m-trans)) (= (hash v-conj) (hash v-vec)) (= (hash l-list) (hash v-vec)))
(def a (atom {}))
(dotimes [i 500] (swap! a assoc (rem i 100) i))
(line "atom" @a)
(println "CAS" (compare-and-set! a (into {} (map (fn [i] [i (+ 400 i)]) (range 100))) {:done true}) @a)
(println "DONE")
