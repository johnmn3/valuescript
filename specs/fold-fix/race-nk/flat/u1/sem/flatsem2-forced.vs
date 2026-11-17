;; 1BRC — the VANILLA program: what a Clojure programmer writes first. Slurp the file, split it into
;; lines, parse each line, fold chunks into a map of station -> [min sum max count] in integer tenths,
;; merge, format. No arrays, no windows, no threads: partition-all is the chunking, and the compiler
;; is what parallelizes the fold. Output byte-identical to the reference (jsref.mjs / cfast):
;; `{name=min/mean/max, ...}` sorted as strings, then `stations=N`; the mean is
;; round-half-away-from-zero over tenths.
;;
;;   vs-mesh vanilla_stream.threads.wasm --workers N -- <file> [<chunk-lines> [phases]]
(ns flatsem2-forced
  (:require [clojure.string :as str]))

(def args (filter #(not= "--" %) *command-line-args*))
(def file (first args))
(def chunk-lines (or (parse-long (second args)) 250000))
(def phases (= "phases" (nth args 2 nil)))

(defn parse-tenths
  "\"-12.3\" -> -123, as an integer (the file's temperatures have exactly one decimal)"
  [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))

(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))

(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))

(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))

(defn merge-stats [m1 m2]
  (reduce-kv (fn [m name s2]
               (if-let [s1 (get m name)]
                 (assoc m name [(min (nth s1 0) (nth s2 0)) (+ (nth s1 1) (nth s2 1)) (max (nth s1 2) (nth s2 2)) (+ (nth s1 3) (nth s2 3))])
                 (assoc m name s2)))
             m1 m2))

(defn fmt-tenths [v]
  (let [neg (neg? v) a (if neg (- v) v)]
    (str (if neg "-" "") (quot a 10) "." (rem a 10))))

(defn round-div [a b]
  (let [neg (neg? a) a (if neg (- a) a) q (quot (+ a (quot b 2)) b)]
    (if neg (- q) q)))

(def t0 (System/nanoTime))
(def text (slurp file))
(def t-slurp (System/nanoTime))
(def lines (str/split-lines text))
(def t-split (System/nanoTime))
(def stats (reduce merge-stats {} (map fold-chunk (partition-all chunk-lines lines))))
(alter-var-root (var stats) (fn [x__row] (if (vs.core/flat-map? x__row) (vs.core/flat-map->map x__row) x__row)))
(def a1 (sort (map (fn [[name s]] (str name "=" (nth s 0) "/" (nth s 1) "/" (nth s 2) "/" (nth s 3))) stats)))
(def a2 (mapv (fn [[k v]] k) stats))
(def a3 (reduce + 0 (map #(nth % 3) (vals stats))))
(def a4 (reduce (fn [acc v] (if (> (count acc) 5) (reduced acc) (conj acc (nth v 0)))) [] (vals stats)))
(def a5 (count stats))
(def a6 [(get stats (first a2)) (get stats "nope") (get stats "nope" :d) (get stats :kw :d)])
(def a7 (mapv (fn [[k v]] (vec (concat [k] v))) stats))
(def a8 (reduce max -100000 (map #(nth % 2) (vals stats))))
(println "A1" (count a1) (first a1) (last a1))
(println "A2" (count a2) (take 3 a2) (hash a2))
(println "A3" a3 "A4" a4 "A5" a5)
(println "A6" a6)
(println "A7" (count a7) (first a7) (hash a7) "A8" a8)
(def b1 (vec (keys stats)))
(println "B" (= a2 b1) (= (mapv first a7) b1) (hash b1) (count (seq stats)) (pr-str (take 2 stats)))
(println "C" (= stats (into {} (map (fn [[k v]] [k v]) stats))) (= (vec (vals stats)) (mapv #(vec (rest %)) a7)))
(def M stats)
(def H (into {} (seq M)))
(def U1START 0)
(defn X-count [m] (count m))
(defn X-get [m k] (get m k))
(defn X-get3 [m k d] (get m k d))
(defn X-contains? [m k] (contains? m k))
(defn X-find [m k] (find m k))
(defn X-seq [m] (seq m))
(defn X-first [m] (first m))
(defn X-next [m] (next m))
(defn X-rest [m] (rest m))
(defn X-keys [m] (keys m))
(defn X-vals [m] (vals m))
(defn X-reduce [f i m] (reduce f i m))
(defn X-reduce2 [f m] (reduce f m))
(defn X-reduce-kv [f i m] (reduce-kv f i m))
(defn X-empty? [m] (empty? m))
(defn X-not-empty? [m] (if (not-empty m) true false))
(defn X-empty [m] (empty m))
(defn X-meta [m] (meta m))
(defn X-with-meta [m x] (with-meta m x))
(defn X-= [a b] (= a b))
(defn X-hash [m] (hash m))
(defn X-pr-str [m] (pr-str m))
(defn X-str [m] (str m))
(defn X-print-str [m] (print-str m))
(defn X-map? [m] (map? m))
(defn X-coll? [m] (coll? m))
(defn X-associative? [m] (associative? m))
(defn X-seqable? [m] (seqable? m))
(defn X-counted? [m] (counted? m))
(defn X-ifn? [m] (ifn? m))
(defn X-assoc [m k v] (assoc m k v))
(defn X-dissoc [m k] (dissoc m k))
(defn X-conj [m x] (conj m x))
(defn X-merge [a b] (merge a b))
(defn X-merge-with [f a b] (merge-with f a b))
(defn X-into [a b] (into a b))
(defn X-update [m k f] (update m k f))
(defn X-update-in [m ks f] (update-in m ks f))
(defn X-assoc-in [m ks v] (assoc-in m ks v))
(defn X-get-in [m ks] (get-in m ks))
(defn X-get-in3 [m ks d] (get-in m ks d))
(defn X-transient [m] (transient m))
(defn X-select-keys [m ks] (select-keys m ks))
;; U1 ops (gen_u1probe.py appends this): every op of the brief's steps 1-2, run over M (the raw FlatMap) and H (the
;; HAMT of the same entries, (vs.core/flat-map->map M)); each line prints both answers and whether they print alike.
;; The X-* names are the mode's prelude: base = the installed pair's own ops; x = the U1 core arms as program defns.
(def K (first (keys H)))
(def K2 (second (keys H)))
(defn show [x]
  (let [s (pr-str x)]
    (if (< 200 (count s)) (str (subs s 0 120) " ...#" (count s) ":" (hash s)) s)))
(defn try-show [f] (try (show (f)) (catch :default e (str "THROWS " (ex-message e)))))
(def ops
  [["count" (fn [m] (X-count m))]
   ["get2" (fn [m] (X-get m K))]
   ["get3-miss" (fn [m] (X-get3 m "nope" :d))]
   ["get3-kw" (fn [m] (X-get3 m :kw :d))]
   ["get2-nil" (fn [m] (X-get m nil))]
   ["contains?" (fn [m] [(X-contains? m K) (X-contains? m "nope") (X-contains? m :kw)])]
   ["find" (fn [m] [(X-find m K) (X-find m "nope")])]
   ["find-entry?" (fn [m] (let [e (X-find m K)] [(key e) (val e) (vector? e) (map-entry? e)]))]
   ["seq-take2" (fn [m] (take 2 (X-seq m)))]
   ["seq-count" (fn [m] (count (X-seq m)))]
   ["seq-all" (fn [m] (vec (X-seq m)))]
   ["first" (fn [m] (X-first m))]
   ["first-entry" (fn [m] (let [e (X-first m)] [(key e) (val e) (map-entry? e)]))]
   ["next" (fn [m] [(count (X-next m)) (first (X-next m))])]
   ["rest" (fn [m] [(count (X-rest m)) (first (X-rest m))])]
   ["keys" (fn [m] (vec (X-keys m)))]
   ["vals" (fn [m] (vec (X-vals m)))]
   ["keys-seq?" (fn [m] [(seq? (X-keys m)) (count (X-keys m))])]
   ["reduce3" (fn [m] (X-reduce (fn [a e] (+ a (nth (val e) 3))) 0 m))]
   ["reduce3-destr" (fn [m] (X-reduce (fn [a [k v]] (conj a k)) [] m))]
   ["reduce3-reduced" (fn [m] (X-reduce (fn [a [k v]] (if (< 2 (count a)) (reduced a) (conj a k))) [] m))]
   ["reduce2" (fn [m] (X-reduce2 (fn [a b] a) m))]
   ["reduce-kv" (fn [m] (X-reduce-kv (fn [a k v] (+ a (nth v 3))) 0 m))]
   ["reduce-kv-order" (fn [m] (X-reduce-kv (fn [a k v] (conj a k)) [] m))]
   ["reduce-kv-reduced" (fn [m] (X-reduce-kv (fn [a k v] (if (< 2 (count a)) (reduced a) (conj a k))) [] m))]
   ["empty?" (fn [m] [(X-empty? m) (X-not-empty? m)])]
   ["empty" (fn [m] (let [e (X-empty m)] [e (map? e) (count e)]))]
   ["meta" (fn [m] (X-meta m))]
   ["with-meta" (fn [m] (let [w (X-with-meta m {:a 1})] [(meta w) (count w) (get w K)]))]
   ["=self" (fn [m] (X-= m m))]
   ["=hamt" (fn [m] [(X-= m H) (X-= H m)])]
   ["=other" (fn [m] [(X-= m {}) (X-= m (assoc H "zz" 1)) (X-= m (keys H)) (X-= m nil)])]
   ["hash" (fn [m] (X-hash m))]
   ["pr-str" (fn [m] (X-pr-str m))]
   ["str" (fn [m] (X-str m))]
   ["print-str" (fn [m] (X-print-str m))]
   ["preds" (fn [m] [(X-map? m) (X-coll? m) (X-associative? m) (X-seqable? m) (X-counted? m) (X-ifn? m)
                     (vector? m) (seq? m) (sequential? m) (set? m)])]
   ["ifn2" (fn [m] (m K))]
   ["ifn3" (fn [m] [(m "nope" :d) (m K2 :d)])]
   ["destr-keys" (fn [m] (let [{:keys [nope] :as all} m] [nope (count all)]))]
   ["destr-strs" (fn [m] (let [{x K} m] x))]
   ["assoc" (fn [m] (let [r (X-assoc m "zz" [1 2 3 4])] [(map? r) (count r) (get r "zz") (get r K)]))]
   ["assoc-existing" (fn [m] (let [r (X-assoc m K 7)] [(count r) (get r K) (= (dissoc r K) (dissoc H K))]))]
   ["assoc-seq" (fn [m] (vec (keys (X-assoc m "zz" 1))))]
   ["dissoc" (fn [m] (let [r (X-dissoc m K)] [(map? r) (count r) (get r K) (vec (keys r))]))]
   ["conj" (fn [m] (let [r (X-conj m ["zz" [1]])] [(count r) (get r "zz")]))]
   ["merge" (fn [m] [(count (X-merge m {"zz" 1})) (X-= (X-merge {} m) H) (count (X-merge {"zz" 1} m))])]
   ["merge-with" (fn [m] (let [r (X-merge-with (fn [a b] (+ (nth a 3) (nth b 3))) m H)] [(count r) (get r K)]))]
   ["into" (fn [m] [(= (X-into {} m) H) (count (X-into m {"zz" 1})) (count (X-into [] m))])]
   ["update" (fn [m] (let [r (X-update m K count)] [(count r) (get r K)]))]
   ["update-in" (fn [m] (get (X-update-in m [K 0] inc) K))]
   ["assoc-in" (fn [m] (get (X-assoc-in m [K 0] 0) K))]
   ["get-in" (fn [m] [(X-get-in m [K 0]) (X-get-in3 m ["nope" 0] :d)])]
   ["transient" (fn [m] (let [r (persistent! (assoc! (X-transient m) "zz" 1))] [(count r) (get r "zz") (get r K)]))]
   ["select-keys" (fn [m] (X-select-keys m [K "nope"]))]
   ["sort-keys" (fn [m] (take 3 (sort (keys m))))]
   ["mapv-entries" (fn [m] (mapv (fn [[k v]] [k (nth v 3)]) m))]
   ["map-key" (fn [m] (vec (map key m)))]
   ["filter" (fn [m] (count (filter (fn [[k v]] (< 0 (nth v 3))) m)))]
   ["vec" (fn [m] (vec m))]
   ["into-vec" (fn [m] (into [] m))]
   ["zipmap" (fn [m] (= (zipmap (keys m) (vals m)) H))]
   ["some" (fn [m] (some (fn [[k v]] (if (= k K) v nil)) m))]
   ["doseq" (fn [m] (let [a (atom 0)] (doseq [[k v] m] (swap! a + (nth v 3))) (deref a)))]
   ["for" (fn [m] (vec (for [[k v] m] k)))]
   ["apply-concat" (fn [m] (count (apply concat m)))]
   ["frequencies-keys" (fn [m] (count (frequencies (map first m))))]
   ["group-by" (fn [m] (count (group-by (fn [e] (count (key e))) m)))]
   ["set-keys" (fn [m] (count (set (keys m))))]
   ["map-of-maps" (fn [m] [(= {:a m} {:a H}) (= [m] [H]) (hash [m])])]
   ])
(def start U1START)
(loop [i start]
  (if (< i (count ops))
    (let [[nm f] (nth ops i)]
      (println "OP" i nm)
      (flush)
      (let [a (try-show (fn [] (f M)))
            b (try-show (fn [] (f H)))]
        (println "  flat" a)
        (println "  hamt" b)
        (println "  SAME" (= a b))
        (flush))
      (recur (inc i)))
    (println "DONE" (count ops))))
(println "FLAT?" (vs.core/flat-map? M))
