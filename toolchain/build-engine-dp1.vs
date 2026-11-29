(ns vs.toolchain.build-engine-dp1
  "DP-1 harness (W2-B): the cost of deriving the unit graph from the REAL var graph, per batch, on the VS tree.
   The var graph is read from the tree's records (read-only): each definition directory under records/<ns>/<name>
   is one var, and its deps file is that var's references — the graph the records tool already stores. This file
   does not edit the analyzer, the records format, or any record. Prints TSV:
   batch_size, n_vars, n_units, n_edges, cost_ms, load1."
  {:vs/lang true}
  (:require [vs.build-engine :as eng]
            [vs.toolchain.bytes :as b]))

(b/init-bytes!)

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

(defn- exists? [p] (some? (stat-type p)))

(defn- join-path [a b]
  (if (= (.charCodeAt a (dec (count a))) 47) (str a b) (str a "/" b)))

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

(defn- hexv [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48)
        (and (>= c 97) (<= c 102)) (- c 87)
        (and (>= c 65) (<= c 70)) (- c 55)
        :else -1))

(defn unesc
  "records unesc, simple form: each %xx (hex) becomes that byte. A name with no % is returned as it is."
  [s]
  (let [n (count s)]
    (loop [i 0 out ""]
      (if (>= i n)
        out
        (if (and (= (.charCodeAt s i) 37) (< (+ i 2) n)
                 (>= (hexv (.charCodeAt s (inc i))) 0)
                 (>= (hexv (.charCodeAt s (+ i 2))) 0))
          (recur (+ i 3)
                 (str out (b/byte-str (+ (* 16 (hexv (.charCodeAt s (inc i))))
                                         (hexv (.charCodeAt s (+ i 2)))))))
          (recur (inc i) (str out (subs s i (inc i)))))))))

(defn- text-lines
  "the newline-separated lines of s, without a trailing empty line"
  [s]
  (if (or (nil? s) (= s ""))
    []
    (let [n (count s)]
      (loop [i 0 start 0 out []]
        (if (>= i n)
          (if (< start i) (conj out (subs s start i)) out)
          (if (= (.charCodeAt s i) 10)
            (let [end (if (and (> i start) (= (.charCodeAt s (dec i)) 13)) (dec i) i)]
              (recur (inc i) (inc i) (if (< start end) (conj out (subs s start end)) out)))
            (recur (inc i) start out)))))))

(defn- var-name
  "the definition's name: unescaped ns-dir / unescaped def-dir. Records store names with no slash under
   the _ namespace; the var is _/name so ns-of groups those defs as one unit, not one unit per def."
  [ns-dir def-dir]
  (str (unesc ns-dir) "/" (unesc def-dir)))

(defn- bare-name?
  "true when s has no / (a deps line or a def with no namespace)"
  [s]
  (loop [i 0]
    (cond (>= i (count s)) true
          (= (.charCodeAt s i) 47) false
          :else (recur (inc i)))))

(defn- resolve-dep
  "a deps-file line as a var name: qualified names stay; a bare name becomes _/name when that
   definition exists in the graph, otherwise stays bare."
  [names dep]
  (if (bare-name? dep)
    (let [q (str "_/" dep)]
      (if (contains? names q) q dep))
    dep))

(defn- resolve-graph
  "var-graph with every bare dep rewritten through resolve-dep"
  [g]
  (let [names (set (keys g))]
    (reduce (fn [out v]
              (assoc out v (set (map (fn [d] (resolve-dep names d)) (or (get g v) #{})))))
            {}
            (keys g))))

(defn records-var-graph
  "the var graph {var-name → #{dep-name}} from a records root (read-only). A definition is a directory that
   contains a record file; its deps file, if present, is its var references, one name a line."
  [root]
  (let [nss (or (list-dir root) [])]
    (when (empty? nss)
      (throw (ex-info (str "dp1: no namespaces under " root) {:root root})))
    (resolve-graph
     (reduce (fn [g ns-dir]
               (let [nd (join-path root ns-dir)]
                 (if-not (dir? nd)
                   g
                   (reduce (fn [g def-dir]
                             (let [dd (join-path nd def-dir)]
                               (if-not (and (dir? dd) (exists? (join-path dd "record")))
                                 g
                                 (let [v (var-name ns-dir def-dir)
                                       deps (set (text-lines (read-file (join-path dd "deps"))))]
                                   (assoc g v deps)))))
                           g
                           (or (list-dir nd) [])))))
             {}
             nss))))

(defn- take-n [xs n]
  (loop [xs (seq xs) i 0 out []]
    (if (or (nil? xs) (>= i n))
      out
      (recur (next xs) (inc i) (conj out (first xs))))))

(defn- subgraph
  "the var-graph restricted to the named vars (keys only); each kept var keeps its full dep set"
  [vg names]
  (reduce (fn [g n] (assoc g n (or (get vg n) #{}))) {} names))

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
  "read the records var-graph at root, measure derive-unit-graph at each batch size, print TSV"
  [root sizes]
  (println "batch_size\tn_vars\tn_units\tn_edges\tcost_ms\tload1")
  (let [t0 (System/currentTimeMillis)
        vg (records-var-graph root)
        t1 (System/currentTimeMillis)
        names (sort (keys vg))
        n (count names)
        n-edges (reduce (fn [c [_ d]] (+ c (count d))) 0 vg)]
    (println (str "graph\tdefs=" n "\tedges=" n-edges "\tload_ms=" (- t1 t0) "\tload1=" (load1) "\troot=" root))
    (when (zero? n)
      (throw (ex-info "dp1: no definitions" {:root root})))
    (doseq [sz sizes]
      (let [k (if (> sz n) n sz)
            g (subgraph vg (take-n names k))]
        (print-row (measure-batch k g))))
    (let [vs-names (vec (filter (fn [s] (and (>= (count s) 3) (= "vs." (subs s 0 3)))) names))
          nv (count vs-names)]
      (println (str "vs_slice	defs=" nv "	of=" n))
      (doseq [sz sizes]
        (let [k (if (> sz nv) nv sz)
              g (subgraph vg (take-n vs-names k))]
          (print-row (assoc (measure-batch k g) :batch-size (str "vs:" k))))))
    n))

;; default: the tree's records, batch sizes up to the full def set
(run-dp1 "records" [16 32 64 128 256 1024 4096 16384 1000000])
