(ns hp
  "hp: the 33-workload Clojure hotpath micro-bench from research/05
   Appendix A, verbatim workloads, adapted to the C0 instrument's ROW
   contract (harness.py): args [reps] [only-row] [warmups]; per timed
   rep prints ROW <name> <ms> <value>. Each rep runs the kernel K times
   (kreps below; initial targets >=150 ms/rep on the TeaVM seat,
   re-factored from measurement in unit 3) and accumulates the values.
   Data setup (the 1e6-element vectors) happens at namespace load,
   untimed, exactly as in 05's E1/E4."
  (:gen-class))

(set! *warn-on-reflection* false)

(defprotocol P (pf [x]))
(deftype A1 [^long v] P (pf [_] v))
(deftype A2 [^long v] P (pf [_] (inc v)))
(deftype A3 [^long v] P (pf [_] (dec v)))
(deftype A4 [^long v] P (pf [_] (* 2 v)))
(defprotocol Q (qf [x]))
(extend-protocol Q
  Long (qf [x] (unchecked-inc x))
  String (qf [x] (count x))
  clojure.lang.Keyword (qf [x] 1)
  clojure.lang.PersistentVector (qf [x] (count x)))
(defmulti mm :t)
(defmethod mm :a [m] 1)
(defmethod mm :b [m] 2)
(defmethod mm :c [m] 3)
(defn varf [& xs] (count xs))
(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))
(defn pfib ^long [^long n] (if (< n 2) n (+ (pfib (- n 1)) (pfib (- n 2)))))
(def ^:dynamic *dv* 1)
(def ^:redef redef-inc (fn [x] (inc x)))

(def N 1000000)
(def maps (vec (for [i (range N)] {:a i :b (* 2 i) :t ([:a :b :c] (mod i 3))})))
(def mono (vec (for [i (range N)] (A1. i))))
(def poly (vec (for [i (range N)] (case (int (mod i 4)) 0 (A1. i) 1 (A2. i) 2 (A3. i) (A4. i)))))
(def qpoly (vec (for [i (range N)] (case (int (mod i 4)) 0 i 1 "abc" 2 :k [1 2]))))
(def fns [inc dec #(* 2 %) #(+ 3 %) #(- % 1) #(bit-and % 7) #(bit-or % 1) identity])
(def strs (vec (for [i (range 100000)] (str "key-" i))))
(def vkeys (vec (for [i (range 100000)] [i (str i)])))
(def dbls (vec (for [i (range N)] (double i))))
(def smap (zipmap strs (range)))

(defn sink [x] x)

(def kreps
  {"fib-boxed-30" 1 "fib-prim-30" 1 "satisfies?" 8 "hashmap-get-str" 4
   "reflective-call" 4 "hinted-call" 4 "delay-deref" 2})

(def workloads
  [["kw-invoke-arraymap"   #(reduce (fn [acc m] (+ acc (long (:a m)))) 0 maps)]
   ["get-arraymap"         #(reduce (fn [acc m] (+ acc (long (get m :b)))) 0 maps)]
   ["destructure-keys"     #(reduce (fn [acc {:keys [a b]}] (+ acc (long a) (long b))) 0 maps)]
   ["proto-inline-mono"    #(reduce (fn [acc x] (+ acc (long (pf x)))) 0 mono)]
   ["proto-inline-poly4"   #(reduce (fn [acc x] (+ acc (long (pf x)))) 0 poly)]
   ["proto-extend-poly4"   #(reduce (fn [acc x] (+ acc (long (qf x)))) 0 qpoly)]
   ["satisfies?"           #(reduce (fn [acc x] (if (satisfies? P x) (inc acc) acc)) 0 (subvec qpoly 0 20000))]
   ["instance?"            #(reduce (fn [acc x] (if (instance? A1 x) (inc acc) acc)) 0 poly)]
   ["multimethod"          #(reduce (fn [acc m] (+ acc (long (mm m)))) 0 maps)]
   ["ifn-megamorphic8"     #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long ((nth fns (bit-and i 7)) i)))) acc))]
   ["apply-restfn"         #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long (apply varf [i i i])))) acc))]
   ["call-restfn"          #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long (varf i i i)))) acc))]
   ["boxed-reduce-+"       #(reduce + (range N))]
   ["prim-loop-+"          #(loop [i 0 acc 0] (if (< i N) (recur (unchecked-inc i) (unchecked-add acc i)) acc))]
   ["boxed-double-+"       #(reduce + dbls)]
   ["fib-boxed-30"         #(fib 30)]
   ["fib-prim-30"          #(pfib 30)]
   ["lazy-map-filter"      #(count (filter even? (map inc (range N))))]
   ["transducer-map-filter" #(count (into [] (comp (map inc) (filter even?)) (range N)))]
   ["seq-walk-vector"      #(loop [s (seq maps) n 0] (if s (recur (next s) (inc n)) n))]
   ["persistent-conj"      #(count (reduce conj [] (range N)))]
   ["transient-conj"       #(count (persistent! (reduce conj! (transient []) (range N))))]
   ["hashmap-assoc-str"    #(count (reduce (fn [m s] (assoc m s 1)) {} strs))]
   ["hashmap-get-str"      #(reduce (fn [acc s] (+ acc (long (get smap s)))) 0 strs)]
   ["hashset-vec-keys"     #(count (into #{} vkeys))]
   ["nth-count-vector"     #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (count (nth maps i)))) acc))]
   ["reflective-call"      #(reduce (fn [acc s] (+ acc (long (.length s)))) 0 strs)]
   ["hinted-call"          #(reduce (fn [acc ^String s] (+ acc (.length s))) 0 strs)]
   ["dynamic-var-deref"    #(binding [*dv* 2] (loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long *dv*))) acc)))]
   ["redef-var-call"       #(loop [i 0 acc 0] (if (< i N) (recur (inc i) (+ acc (long (redef-inc i)))) acc))]
   ["atom-swap"            #(let [a (atom 0)] (dotimes [_ N] (swap! a inc)) @a)]
   ["str-build"            #(count (apply str (interpose "," (range 100000))))]
   ["delay-deref"          #(let [ds (mapv (fn [i] (delay i)) (range 100000))] (reduce (fn [acc d] (+ acc (long @d) (long @d))) 0 ds))]])

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn -main [& args]
  (let [reps (if (>= (count args) 1) (Long/parseLong (first args)) 5)
        only (second args)
        warmups (if (>= (count args) 3) (Long/parseLong (nth args 2)) 1)]
    (doseq [[nm f] workloads :when (or (nil? only) (= only nm))]
      (let [k (get kreps nm 2)
            run (fn [] (loop [i 0 acc 0] (if (< i k) (recur (inc i) (+ acc (long (f)))) acc)))]
        (dotimes [_ warmups] (run))
        (dotimes [_ reps]
          (let [t (now-ms) v (run)]
            (.println System/out (str "ROW " nm " " (format "%.2f" (- (now-ms) t)) " " v))))))
    (.println System/out "HP DONE")))
