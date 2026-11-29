(ns vs.toolchain.build-engine-dp1
  "DP-1 harness (W2-B): the cost of deriving the unit graph from the var graph, per batch, on the real VS tree.
   Prints TSV rows: batch_size, n_vars, n_units, n_edges, cost_ms, load1. Does not edit the analyzer.
   The var graph here is built from the tree's .vs files (one var per file; a parent-namespace edge when
   the parent is in the batch). That is a stand-in for the analyzer's var graph, clearly named; the
   derivation under test is vs.build-engine/derive-unit-graph, the function DP-1 decides on."
  {:vs/lang true}
  (:require [vs.build-engine :as eng]))

(defn- u64-at [s k]
  (loop [j 7 v 0]
    (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- list-dir
  "the names in directory p without . and .., or nil"
  [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil acc)
        (let [n (count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl)
                                       (if (or (= nm ".") (= nm "..")) acc (conj acc nm))
                                       (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) acc (recur c acc)))))))

(defn- stat-type [p]
  (let [r (wasi/path-filestat p)]
    (if (number? r) nil (.charCodeAt r 16))))

(defn- dir? [p] (= 3 (stat-type p)))

(defn- read-file [p]
  (let [r (wasi/path-read p)]
    (if (number? r) nil r)))

(defn- ends-vs? [nm]
  (let [n (count nm)]
    (and (>= n 3) (= ".vs" (subs nm (- n 3) n)))))

(defn- join-path [a b]
  (if (= (.charCodeAt a (dec (count a))) 47) (str a b) (str a "/" b)))

(defn- walk-vs
  "the relative .vs paths under dir, rooted at prefix (prefix is the path as joined so far)"
  [dir prefix]
  (let [names (or (list-dir dir) [])]
    (reduce (fn [out nm]
              (let [p (join-path dir nm)
                    rel (if (= prefix "") nm (join-path prefix nm))]
                (cond (dir? p) (into out (walk-vs p rel))
                      (ends-vs? nm) (conj out rel)
                      :else out)))
            []
            names)))

(defn- slash-to-dot [s]
  (loop [i 0 out ""]
    (if (>= i (count s))
      out
      (let [c (.charCodeAt s i)
            ch (if (= c 47) "." (subs s i (inc i)))]
        (recur (inc i) (str out ch))))))

(defn- ns-from-rel
  "src/vs/toolchain/sha256.vs → vs.toolchain.sha256 ; a path not under src/ is the dotted path without .vs"
  [rel]
  (let [noext (subs rel 0 (- (count rel) 3))
        body  (if (= "src/" (subs noext 0 (min 4 (count noext)))) (subs noext 4) noext)]
    (slash-to-dot body)))

(defn- first-token [s]
  (loop [i 0]
    (cond (>= i (count s)) s
          (= (.charCodeAt s i) 32) (subs s 0 i)
          :else (recur (inc i)))))

(defn load1
  "the 1-minute load average: /proc/loadavg when preopened, else cwd file dp1-loadavg, else unreadable"
  []
  (let [s (or (read-file "/proc/loadavg") (read-file "dp1-loadavg"))]
    (if (nil? s) "unreadable" (first-token s))))

(defn- var-of [ns-name] (symbol ns-name "form"))

(defn- parent-ns
  "vs.toolchain.sha256 → vs.toolchain, or nil when the name has no dot"
  [ns-name]
  (loop [i (dec (count ns-name))]
    (cond (< i 0) nil
          (= (.charCodeAt ns-name i) 46) (subs ns-name 0 i)
          :else (recur (dec i)))))

(defn var-graph-of
  "a var-graph {var → #{var}} from rel-paths. One var per file (the real tree's namespaces).
   A cheap structural edge is added to the parent namespace when that parent is also in the
   batch (vs.toolchain.sha256 → vs.toolchain). File-text scanning is not used: a previous
   O(n^2) mention-scan stalled the first run past 60 s before the larger batches, while
   derive-unit-graph itself was 2–6 ms on the small batches. The analyzer's true var graph
   is the compose-time input; this stand-in is the real file set and a parent-ns edge set."
  [root rels]
  (let [names (mapv ns-from-rel rels)
        present (set names)]
    (reduce (fn [g nsn]
              (let [src (var-of nsn)
                    p (parent-ns nsn)
                    deps (if (and p (contains? present p)) #{(var-of p)} #{})]
                (assoc g src deps)))
            {}
            names)))

(defn- take-n [xs n]
  (loop [xs (seq xs) i 0 out []]
    (if (or (nil? xs) (>= i n))
      out
      (recur (next xs) (inc i) (conj out (first xs))))))

(defn measure-batch
  "one DP-1 row: derive the unit graph of vg, with load1 sampled at the start of the derivation"
  [batch-size vg]
  (let [l1 (load1)
        t0 (System/currentTimeMillis)
        g  (eng/derive-unit-graph vg)
        t1 (System/currentTimeMillis)
        n-edges (reduce (fn [n [_ deps]] (+ n (count deps))) 0 vg)]
    {:batch-size batch-size
     :n-vars (count vg)
     :n-units (count (:units g))
     :n-edges n-edges
     :cost-ms (- t1 t0)
     :load1 l1}))

(defn print-row [m]
  (println (str (:batch-size m) "\t" (:n-vars m) "\t" (:n-units m) "\t" (:n-edges m) "\t"
                (:cost-ms m) "\t" (:load1 m))))

(defn run-dp1
  "walk root (the tree), build the var-graph, measure derive-unit-graph at each batch size, print TSV"
  [root sizes]
  (println "batch_size\tn_vars\tn_units\tn_edges\tcost_ms\tload1")
  (let [rels (sort (walk-vs root "src/vs"))
        n    (count rels)]
    (when (zero? n)
      (println (str "DP1-ERROR: no .vs files under " root " (list-dir failed or empty)"))
      (throw (ex-info "dp1: no files" {:root root})))
    (doseq [sz sizes]
      (let [k  (if (> sz n) n sz)
            vg (var-graph-of "." (take-n rels k))]
        (print-row (measure-batch k vg))))
    n))

;; default: the real src/vs tree, batch sizes 16 32 64 128 256 and the whole tree
(run-dp1 "src/vs" [16 32 64 128 256 100000])
