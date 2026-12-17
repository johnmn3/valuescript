(ns vs.toolchain.build-engine-dp1
  "DP-1 harness (W2-B): the cost of deriving the unit graph from the REAL var graph, per batch, on the VS tree.
   The var graph is read from the tree's records (read-only): each definition directory under records/<ns>/<name>
   is one var, and its deps file is that var's references — the graph the records tool already stores. This file
   does not edit the analyzer, the records format, or any record. Prints TSV:
   batch_size, n_vars, n_units, n_edges, cost_ms, load1."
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
        (let [n (vs.core/byte-count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (vs.core/byte-subs r (+ k 24) (+ k 24 nl))]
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
  (if (= (.charCodeAt a (dec (vs.core/byte-count a))) 47) (str a b) (str a "/" b)))

(defn- first-token [s]
  (loop [i 0]
    (cond (>= i (vs.core/byte-count s)) s
          (= (.charCodeAt s i) 32) (vs.core/byte-subs s 0 i)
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
  (let [n (vs.core/byte-count s)]
    (loop [i 0 out ""]
      (if (>= i n)
        out
        (if (and (= (.charCodeAt s i) 37) (< (+ i 2) n)
                 (>= (hexv (.charCodeAt s (inc i))) 0)
                 (>= (hexv (.charCodeAt s (+ i 2))) 0))
          (recur (+ i 3)
                 (str out (b/byte-str (+ (* 16 (hexv (.charCodeAt s (inc i))))
                                         (hexv (.charCodeAt s (+ i 2)))))))
          (recur (inc i) (str out (vs.core/byte-subs s i (inc i)))))))))

(defn- text-lines
  "the newline-separated lines of s, without a trailing empty line"
  [s]
  (if (or (nil? s) (= s ""))
    []
    (let [n (vs.core/byte-count s)]
      (loop [i 0 start 0 out []]
        (if (>= i n)
          (if (< start i) (conj out (vs.core/byte-subs s start i)) out)
          (if (= (.charCodeAt s i) 10)
            (let [end (if (and (> i start) (= (.charCodeAt s (dec i)) 13)) (dec i) i)]
              (recur (inc i) (inc i) (if (< start end) (conj out (vs.core/byte-subs s start end)) out)))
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
    (cond (>= i (vs.core/byte-count s)) true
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

(defn- first-with-prefix
  "the first n of sorted names that begin with prefix"
  [names prefix n]
  (let [p (count prefix)]
    (take-n (filter (fn [s] (and (>= (count s) p) (= prefix (subs s 0 p)))) names) n)))

(defn- flipped-deps
  "a slightly edited dep set for v: add vs.macros/defn-core if missing, else vs.analyzer/sq-normalize,
   else drop the first dep. Always a real change when v has any other def to point at."
  [vg v]
  (let [d (set (or (get vg v) #{}))
        a "vs.macros/defn-core"
        b "vs.analyzer/sq-normalize"]
    (cond (not (contains? d a)) (conj d a)
          (not (contains? d b)) (conj d b)
          (seq d) (disj d (first (sort d)))
          :else (conj d a))))

(defn- join-names [xs]
  (loop [xs (seq xs) out ""]
    (if (nil? xs)
      out
      (recur (next xs) (if (= out "") (str (first xs)) (str out "," (first xs)))))))

(defn- inc-batches
  "realistic edit batches: 1, 4, 16, 64 real defs drawn from vs.core, vs.analyzer and vs.macros
   (first N of each namespace's sorted def names). 1 = first vs.core def; 4 = 2+2; 16 = 8+4+4; 64 = 32+16+16."
  [names]
  (let [core (first-with-prefix names "vs.core/" 32)
        an   (first-with-prefix names "vs.analyzer/" 16)
        mac  (first-with-prefix names "vs.macros/" 16)]
    [[1  (take-n core 1)]
     [4  (into (take-n core 2) (take-n an 2))]
     [16 (into (into (take-n core 8) (take-n an 4)) (take-n mac 4))]
     [64 (into (into core an) mac)]]))

(defn run-dp1-inc
  "load the records var-graph once, derive-unit-graph once, index-unit-graph once (all one-time,
   printed separately), then measure apply-var-edit for realistic batches of 1, 4, 16, 64 changed
   defs. Each row is the edit cost only; it does not include load, derive, or index."
  [root]
  (let [t0 (System/currentTimeMillis)
        vg (records-var-graph root)
        t1 (System/currentTimeMillis)
        names (sort (keys vg))
        t2 (System/currentTimeMillis)
        g0 (eng/derive-unit-graph vg)
        t3 (System/currentTimeMillis)
        gx (eng/index-unit-graph g0)
        t4 (System/currentTimeMillis)]
    (println (str "one_time	load_ms=" (- t1 t0) "	derive_ms=" (- t3 t2)
                  "	index_ms=" (- t4 t3)
                  "	defs=" (count vg) "	units=" (count (:units gx))
                  "	load1=" (load1) "	root=" root))
    (println "batch_size	cost_ms	load1	defs")
    (doseq [[k picked] (inc-batches names)]
      (let [put (into {} (map (fn [v] [v (flipped-deps vg v)]) picked))
            l1  (load1)
            s0  (System/currentTimeMillis)
            gi  (eng/apply-var-edit gx put)
            s1  (System/currentTimeMillis)]
        (println (str k "	" (- s1 s0) "	" l1 "	" (join-names picked)))
        ;; keep gi referenced so the edit is not DCE'd; a cheap sanity on unit count
        (when (nil? (:units gi))
          (throw (ex-info "dp1-inc: apply-var-edit returned no units" {:k k})))))))

(defn- derive-shape
  "the 2b518b derive-unit-graph: units and edges only, no :vars / :members / :referrers / :edge-n"
  [var-graph]
  (let [vars (keys var-graph)
        g0   (reduce (fn [g v] (eng/add-unit g (eng/ns-of v) :ns)) (eng/empty-graph) vars)]
    (reduce (fn [g v]
              (let [src (eng/ns-of v)]
                (reduce (fn [g w]
                          (let [dst (eng/ns-of w)]
                            (if (= src dst) g (eng/add-dep g src dst))))
                        g
                        (or (get var-graph v) #{}))))
            g0
            vars)))

(defn- timed
  "run f, print label / cost_ms / load1, return f's value"
  [label f]
  (let [l1 (load1)
        t0 (System/currentTimeMillis)
        v  (f)
        t1 (System/currentTimeMillis)]
    (println (str label "	" (- t1 t0) "	" l1))
    v))

(defn run-dp1-explain
  "time derive-unit-graph against the 2b518b shape-only algorithm, then index-unit-graph, twice."
  [root]
  (let [t0 (System/currentTimeMillis)
        vg (records-var-graph root)
        t1 (System/currentTimeMillis)]
    (println (str "one_time	load_ms=" (- t1 t0) "	defs=" (count vg)
                  "	edges=" (reduce (fn [n [_ d]] (+ n (count d))) 0 vg)
                  "	load1=" (load1) "	root=" root))
    (println "phase	cost_ms	load1")
    (let [g-cur1 (timed "derive-unit-graph-1" (fn [] (eng/derive-unit-graph vg)))
          g-shp1 (timed "derive-shape-2b518b-1" (fn [] (derive-shape vg)))
          g-idx1 (timed "index-unit-graph-1" (fn [] (eng/index-unit-graph g-cur1)))
          g-cur2 (timed "derive-unit-graph-2" (fn [] (eng/derive-unit-graph vg)))
          g-shp2 (timed "derive-shape-2b518b-2" (fn [] (derive-shape vg)))
          g-idx2 (timed "index-unit-graph-2" (fn [] (eng/index-unit-graph g-cur2)))]
      (println (str "units_derive=" (count (:units g-cur1))
                    "	units_shape=" (count (:units g-shp1))
                    "	edge_n_derive=" (if (nil? (:edge-n g-cur1)) "no" "yes")
                    "	edge_n_indexed=" (if (nil? (:edge-n g-idx1)) "no" "yes")
                    "	units_derive2=" (count (:units g-cur2))
                    "	units_shape2=" (count (:units g-shp2))
                    "	edge_n_indexed2=" (if (nil? (:edge-n g-idx2)) "no" "yes"))))))

;; default: incremental edits with derive and index timed separately
(run-dp1-inc "records")
