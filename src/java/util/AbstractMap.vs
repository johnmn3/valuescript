(ns java.util.AbstractMap
  "java.util.AbstractMap — every java.util.Map method, once, for the map shims (UP1 A6c; A6-CONTRACT.md §4):
   java.util.HashMap, LinkedHashMap, TreeMap, Hashtable, Properties and java.util.concurrent.ConcurrentHashMap
   register as its subclasses (or reuse -methods) and differ only in ordering and null rules.

   A map is mutable, as the JDK's is: {:vs-type \"<fqcn>\" :state <atom>} — every alias sees each put. The state is
   {:m {k v} :ks [k …]} (insertion order: HashMap, LinkedHashMap, ConcurrentHashMap) or {:sorted true :cmp <comparator
   or nil> :es [[k v] …]} (key order: TreeMap — the comparator decides key identity, as compare = 0 does in the
   JDK). Keys are ValueScript values, equal by = (Clojure's, since unit N: 1 and
   1.0 are two keys, as a Long and a Double are in the JDK).

   keySet / values / entrySet answer SNAPSHOT vectors in iteration order (entries are map entries — vs.core/rt-map-entry,
   the [k v] vector key / val / destructuring read) — not live views: a removal through one does not reach the map.
   Named limit: HashMap iterates in insertion order, not the JDK's hash-bucket order (equal for the small
   ascending-key maps most code builds; a printed HashMap of other keys may order differently)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.AbstractCollection :as ac]
            [java.util.Iterator :as it]))

;; ── the state ─────────────────────────────────────────────────────────────────────────────────────────────────
(defn -empty-state [sorted? cmp]
  (if sorted? {:sorted true :cmp cmp :es []} {:m {} :ks []}))

(defn -bsearch
  "[found? index] of key k in the sorted entries es under comparator cmp (index: where it is, or would go)"
  [es cmp k]
  (when (and (nil? k) (nil? cmp)) (i/throw! "java.lang.NullPointerException" nil))
  (loop [lo 0 hi (- (count es) 1)]
    (if (> lo hi)
      [false lo]
      (let [mid (quot (+ lo hi) 2)
            r   (ac/-compare-with cmp (first (nth es mid)) k)]
        (cond (< r 0) (recur (+ mid 1) hi)
              (> r 0) (recur lo (- mid 1))
              :else [true mid])))))

(defn -find
  "the entry [k v] of key k, or nil"
  [st k]
  (if (true? (get st :sorted))
    (let [r (-bsearch (get st :es) (get st :cmp) k)] (if (first r) (nth (get st :es) (second r)) nil))
    (let [m (get st :m)] (if (contains? m k) [k (get m k)] nil))))

(defn -put [st k v]
  (if (true? (get st :sorted))
    (let [es (get st :es) r (-bsearch es (get st :cmp) k) n (second r)]
      (if (first r)
        (assoc st :es (assoc es n [(first (nth es n)) v]))
        (assoc st :es (vec (concat (subvec es 0 n) [[k v]] (subvec es n))))))
    (let [m (get st :m)]
      (if (contains? m k)
        (assoc st :m (assoc m k v))
        (assoc st :m (assoc m k v) :ks (conj (get st :ks) k))))))

(defn -del [st k]
  (if (true? (get st :sorted))
    (let [es (get st :es) r (-bsearch es (get st :cmp) k) n (second r)]
      (if (first r) (assoc st :es (vec (concat (subvec es 0 n) (subvec es (+ n 1))))) st))
    (let [m (get st :m)]
      (if (contains? m k)
        (assoc st :m (dissoc m k) :ks (vec (remove (fn [x] (= x k)) (get st :ks))))
        st))))

(defn -entries
  "the entries in iteration order, each a map entry (vs.core/rt-map-entry: the [k v] vector key and val accept —
   a plain [k v] is no Map$Entry since UP1 unit 12, so key / val threw ClassCastException on a HashMap's entries;
   MEASURED 2026-11-18, (map key <HashMap>) and (keys <HashMap>) on the landed pair c6d600c02)"
  [st]
  (if (true? (get st :sorted))
    (mapv (fn [e] (vs.core/rt-map-entry (nth e 0) (nth e 1))) (get st :es))
    (let [m (get st :m)] (mapv (fn [k] (vs.core/rt-map-entry k (get m k))) (get st :ks)))))

(defn -count [st] (if (true? (get st :sorted)) (count (get st :es)) (count (get st :m))))

(defn -clear [st] (-empty-state (true? (get st :sorted)) (get st :cmp)))

;; ── instances ─────────────────────────────────────────────────────────────────────────────────────────────────
(defn -st [this] (deref (get this :state)))
(defn -update! [this f] (swap! (get this :state) f) nil)

(defn -as-entries
  "the entries [k v] of a map value (a map shim, or a ValueScript map), or nil when o is no map"
  [o]
  (cond (nil? o) nil
        (and (ac/-shim? o) (ac/-has-method? o "entrySet")) (vec (i/invoke o "entrySet"))
        (and (map? o) (not (string? (get o :vs-type)))) (vec (seq o))
        :else nil))

(defn -new
  "a new, empty map of class fqcn (sorted? with comparator cmp, nil for natural order)"
  [fqcn sorted? cmp]
  (i/new-object fqcn {:state (atom (-empty-state sorted? cmp))}))

(defn -from
  "a map of class fqcn holding the entries of the map m (NullPointerException for nil)"
  [fqcn sorted? cmp m]
  (let [es (-as-entries m)]
    (when (nil? es) (i/throw! "java.lang.NullPointerException" nil))
    (i/new-object fqcn {:state (atom (reduce (fn [st e] (-put st (first e) (second e))) (-empty-state sorted? cmp) es))})))

(defn -lookup
  "a map value's entry for k: a shim's containsKey / get, a ValueScript map's"
  [o k]
  (if (ac/-shim? o)
    (if (true? (i/invoke o "containsKey" k)) [k (i/invoke o "get" k)] nil)
    (if (contains? o k) [k (get o k)] nil)))

(defn -equals [this o]
  (or (identical? this o)
      (let [oes (-as-entries o)
            es  (-entries (-st this))]
        (and (not (nil? oes))
             (= (count oes) (count es))
             (every? (fn [e] (let [f (-lookup o (first e))]
                               (and (not (nil? f)) (ac/-java-equals (second e) (second f)))))
                     es)))))

(defn -to-string [this]
  (let [s (fn [x] (if (identical? x this) "(this Map)" (ac/-java-str x)))]
    (str "{" (cs/join ", " (map (fn [e] (str (s (first e)) "=" (s (second e)))) (-entries (-st this)))) "}")))

;; ── the Map methods ───────────────────────────────────────────────────────────────────────────────────────────
(defn -get [this k] (second (-find (-st this) k)))

(defn -put! [this k v]
  (let [old (-find (-st this) k)]
    (-update! this (fn [st] (-put st k v)))
    (second old)))

(defn -remove! [this k]
  (let [old (-find (-st this) k)]
    (-update! this (fn [st] (-del st k)))
    (second old)))

(defn -compute! [this k f]
  (let [old (-find (-st this) k)
        nv  (ac/-fn2 f k (second old) "apply")]
    (if (nil? nv)
      (do (when (not (nil? old)) (-remove! this k)) nil)
      (do (-put! this k nv) nv))))

(defn -compute-if-absent! [this k f]
  (let [old (second (-find (-st this) k))]
    (if (nil? old)
      (let [nv (ac/-fn1 f k "apply")] (if (nil? nv) nil (do (-put! this k nv) nv)))
      old)))

(defn -compute-if-present! [this k f]
  (let [old (second (-find (-st this) k))]
    (if (nil? old)
      nil
      (let [nv (ac/-fn2 f k old "apply")] (if (nil? nv) (do (-remove! this k) nil) (do (-put! this k nv) nv))))))

(defn -merge! [this k v f]
  (when (nil? v) (i/throw! "java.lang.NullPointerException" nil))
  (let [old (second (-find (-st this) k))
        nv  (if (nil? old) v (ac/-fn2 f old v "apply"))]
    (if (nil? nv) (do (-remove! this k) nil) (do (-put! this k nv) nv))))

(def -methods
  {"size"          (fn [this] (-count (-st this)))
   "isEmpty"       (fn [this] (= 0 (-count (-st this))))
   "get"           (fn [this k] (-get this k))
   "getOrDefault"  (fn [this k d] (let [e (-find (-st this) k)] (if (nil? e) d (second e))))
   "containsKey"   (fn [this k] (not (nil? (-find (-st this) k))))
   "containsValue" (fn [this v] (true? (some (fn [e] (ac/-java-equals v (second e))) (-entries (-st this)))))
   "put"           (fn [this k v] (-put! this k v))
   "putAll"        (fn [this m]
                     (let [es (-as-entries m)]
                       (when (nil? es) (i/throw! "java.lang.NullPointerException" nil))
                       (doseq [e es] (-put! this (first e) (second e)))
                       nil))
   "putIfAbsent"   (fn [this k v] (let [old (second (-find (-st this) k))] (if (nil? old) (do (-put! this k v) nil) old)))
   "remove"        (fn
                     ([this k] (-remove! this k))
                     ([this k v] (let [old (-find (-st this) k)]
                                   (if (and (not (nil? old)) (ac/-java-equals (second old) v))
                                     (do (-remove! this k) true)
                                     false))))
   "replace"       (fn
                     ([this k v] (if (nil? (-find (-st this) k)) nil (-put! this k v)))
                     ([this k ov nv] (let [old (-find (-st this) k)]
                                       (if (and (not (nil? old)) (ac/-java-equals (second old) ov))
                                         (do (-put! this k nv) true)
                                         false))))
   "clear"         (fn [this] (-update! this -clear))
   "keySet"        (fn [this] (mapv first (-entries (-st this))))
   "values"        (fn [this] (mapv second (-entries (-st this))))
   "entrySet"      (fn [this] (-entries (-st this)))
   "forEach"       (fn [this f] (doseq [e (-entries (-st this))] (ac/-fn2 f (first e) (second e) "accept")) nil)
   "compute"       (fn [this k f] (-compute! this k f))
   "computeIfAbsent" (fn [this k f] (-compute-if-absent! this k f))
   "computeIfPresent" (fn [this k f] (-compute-if-present! this k f))
   "merge"         (fn [this k v f] (-merge! this k v f))
   "replaceAll"    (fn [this f]
                     (doseq [e (-entries (-st this))] (-put! this (first e) (ac/-fn2 f (first e) (second e) "apply")))
                     nil)
   "equals"        (fn [this o] (-equals this o))
   "hashCode"      (fn [this]
                     (reduce (fn [h e] (ac/-int32 (+ h (bit-xor (ac/-java-hash (first e)) (ac/-java-hash (second e))))))
                             0 (-entries (-st this))))
   "toString"      (fn [this] (-to-string this))
   "clone"         (fn [this] (i/new-object (get this :vs-type) {:state (atom (-st this))}))})

(i/register-class! "java.util.AbstractMap"
  {:super "java.lang.Object"
   :interfaces ["java.util.Map"]
   :methods -methods})
