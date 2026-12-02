(ns vs.bench.records-micro
  "micro <file> — the runtime's per-operation costs the records tool is made of, each a loop timed by the wall clock
   (System/currentTimeMillis), printed as `MICRO <op> <n> <ms> <us/op>`. <file> is any file of about a record's size
   (a `record` of the tree). Compiled and run as the records tool is:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ micro.wasm <file>"
  {:vs/lang true}
  (:require [clojure.string :as str]))

(defn- now [] (System/currentTimeMillis))

(defn- report [op n t0]
  (let [ms (- (now) t0)]
    (println (str "MICRO " op " " n " " ms " ms " (/ (* 1000.0 ms) n) " us/op"))))

(defn- bench [f]
  (let [a (vec *command-line-args*)
        p (get a 0)
        raw (wasi/path-read p)
        n 20000]
    (println (str "MICRO-FILE " p " " (count raw) " bytes"))
    ;; a loop alone
    (let [t (now)] (loop [i 0 s 0] (if (< i 1000000) (recur (inc i) (+ s i)) s)) (report "loop" 1000000 t))
    ;; persistent map: assoc into a growing map, string keys
    (let [t (now)] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (str "k" i) i)) (count m))) (report "map-assoc-grow" n t))
    ;; a small map literal
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) {:name i :source i :span i :order i :link i :layout i :mods i}) x)) (report "map-literal-7" n t))
    ;; keyword get from a small map
    (let [m {:name 1 :source 2 :span 3 :order 4 :link 5 :layout 6 :mods 7}
          t (now)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (:span m))) s)) (report "kw-get-small" n t))
    ;; get from a big map
    (let [big (loop [i 0 m (transient {})] (if (< i n) (recur (inc i) (assoc! m (str "k" i) i)) (persistent! m)))
          t (now)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (get big (str "k" i)))) s)) (report "map-get-big(+str)" n t))
    ;; transient assoc!
    (let [t (now)] (loop [i 0 m (transient {})] (if (< i n) (recur (inc i) (assoc! m (str "k" i) i)) (count (persistent! m)))) (report "map-assoc!-grow" n t))
    ;; str alone (the key building above)
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (str "k" i)) x)) (report "str-k-i" n t))
    ;; vector conj
    (let [t (now)] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))) (report "vec-conj" n t))
    ;; set conj / contains?
    (let [t (now) s (loop [i 0 s #{}] (if (< i n) (recur (inc i) (conj s i)) s))] (report "set-conj-int" n t)
         (let [t (now)] (loop [i 0 c 0] (if (< i n) (recur (inc i) (if (contains? s i) (inc c) c)) c)) (report "set-contains-int" n t)))
    ;; atom swap! assoc
    (let [a (atom {}) t (now)] (loop [i 0] (when (< i n) (swap! a assoc i i) (recur (inc i)))) (report "atom-swap-assoc" n t))
    ;; reduce over a vector with a fn
    (let [v (vec (range n)) t (now)] (reduce (fn [s x] (+ s x)) 0 v) (report "reduce-vec" n t))
    ;; destructuring a 2-vector in reduce
    (let [v (vec (map (fn [i] [i i]) (range n))) t (now)] (reduce (fn [s [a b]] (+ s a b)) 0 v) (report "reduce-destructure-pair" n t))
    ;; the record's bytes: charCodeAt walk, subs, index-of, sha
    (let [m (count raw) t (now)] (loop [k 0] (when (< k 50) (loop [i 0 s 0] (if (< i m) (recur (inc i) (+ s (.charCodeAt raw i))) s)) (recur (inc k)))) (report "charCodeAt-byte" (* 50 m) t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (subs raw 10 60)) x)) (report "subs-50" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (str/index-of raw "\nminter " 0)) x)) (report "index-of-record" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (vs.core/rt-crypto-sha256 raw)) x)) (report "sha256-record" n t))
    (let [t (now)] (loop [i 0 x nil] (if (< i 2000) (recur (inc i) (wasi/path-read p)) x)) (report "path-read-record" 2000 t))
    (let [t (now)] (loop [i 0 x nil] (if (< i n) (recur (inc i) (= (subs raw 0 7) "minter ")) x)) (report "subs-eq-prefix" n t))
    0))

(System/exit (bench nil))
