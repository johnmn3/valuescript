(ns em4.differential-eve
    "EM4 C5: the eve side of the differential suite (em4.differential) — eve's map, vector, set, list, sorted map and set
   and atom, built by eve's constructors and driven through eve.core, the vocabulary every eve value answers on every
   host (on the JVM it is clojure.core's; on babashka and ValueScript eve.core's protocols). An eve value is told apart
   by its type key (eve.deftype-proto.data/ISabpType), which every eve type carries, and walked to host data for the
   digest. eve.sorted's constructors come in as an argument (em4.differential-eve-sorted passes them): on this base's
   builder eve.sorted does not compile on VS — its ->SortedNode / ->EveSortedMap / ->EveSortedSet redefine the
   deftype's own ->T and a call of 4 or more arguments to a redefined name is an emit-gap (JIT-03's family; seed
   ../probes/redef_wide_call.vs) — so the VS program runs the other kinds without it."
    (:require [eve.core :as e]
              [eve.deftype-proto.data :as d]
              [eve.map :as m]
              [eve.vec :as v]
              [eve.set :as s]
              [eve.list :as l]
              [eve.atom :as ea]))

(defn- type-key [x] (when (satisfies? d/ISabpType x) (d/-sabp-type-key x)))

(defn ->host
      "x with every eve value in it walked to the host's own collection of the same contents"
      [x]
      (let [k (type-key x)]
           (cond
            (= k "eve.map/EveHashMap") (into {} (map (fn [en] [(->host (key en)) (->host (val en))]) (e/seq x)))
            (= k "eve.set/EveHashSet") (into #{} (map ->host (e/seq x)))
      ;; a sorted collection in its own order: the host's sorted map / set of the same keys (the suite's sorted keys
      ;; are longs, which compare)
            (= k "eve.sorted/EveSortedMap") (into (sorted-map) (map (fn [en] [(->host (key en)) (->host (val en))]) (e/seq x)))
            (= k "eve.sorted/EveSortedSet") (into (sorted-set) (map ->host (e/seq x)))
            (= k "eve.vec/EveVector") (mapv ->host (e/seq x))
            (= k "eve.list/EveList") (apply list (map ->host (e/seq x)))
            (map? x) (into {} (map (fn [[a b]] [(->host a) (->host b)]) x))
            (set? x) (into #{} (map ->host x))
            (vector? x) (mapv ->host x)
            (seq? x) (apply list (map ->host x))
            :else x)))

(defn- t-op [t [o a b]]
       (case o
             :conj! (e/conj! t a)
             :assoc! (e/assoc! t a b)
             :dissoc! (e/-dissoc! t a)
             :disj! (e/-disjoin! t a)))

(defn- no-sorted [& _] (throw (ex-info "eve.sorted is not in this program (em4.differential-eve-sorted)" {})))

(defn impl-eve
      "eve's collections through eve.core; sorted, when given, is eve.sorted's {:sorted-map :sorted-set :subseq :rsubseq}"
      ([] (impl-eve nil))
      ([sorted]
       (let [smap (or (:sorted-map sorted) no-sorted) sset (or (:sorted-set sorted) no-sorted)
             sub (or (:subseq sorted) no-sorted) rsub (or (:rsubseq sorted) no-sorted)]
            {:name :eve
             :empty (fn [kind] (case kind
                                     :map (m/empty-hash-map) :vec (v/empty-vec) :set (s/empty-hash-set) :list (l/empty-list)
                                     :sorted-map (smap) :sorted-set (sset)))
   ;; an atom is given host data, which it writes into its own domain (an eve value built in another domain it
   ;; refuses: "swap!: Eve value was allocated in a different slab domain" — eve's store door today)
             :atom (fn [val] (ea/atom (->host val)))
             :->host ->host
             :hash e/-hash
             :count e/count :seq e/seq :get e/get :contains? e/contains?
             :find (fn [c k] (when (e/contains? c k) (first {k (e/get c k)})))
             :assoc e/assoc :dissoc e/dissoc :conj e/conj :disj e/disj :nth e/nth :pop e/pop :peek e/peek
             :first e/first :rest e/rest
             :merge (fn [c x] (reduce (fn [acc [k val]] (e/assoc acc k val)) c x))
             :select-keys (fn [c ks] (reduce (fn [acc k] (if (e/contains? c k) (assoc acc k (e/get c k)) acc)) {} ks))
             :update (fn [c k f] (e/assoc c k (f (e/get c k))))
             :subvec e/subvec :rseq e/rseq
             :subseq-ge (fn [c k] (sub c >= k)) :rsubseq-le (fn [c k] (rsub c <= k))
             :transient (fn [c ops] (e/persistent! (reduce t-op (e/transient c) ops)))
             :swap! swap! :reset! (fn [a val] (reset! a (->host val))) :compare-and-set! compare-and-set! :swap-vals! swap-vals!
             :deref deref})))
