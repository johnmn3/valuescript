;; bench_flat.clj (v2) — the flat read/write hot paths on the JVM, one line per measurement: the minimum of 5 timed
;; runs after warm-up. Warm-up is adaptive (v1 warmed 3 runs flat, which left the cheap loops in the interpreter or C1:
;; its first corpus read "column door scan-sum" at 48.9 ns/row, the second corpus at 18.1): unmeasured runs repeat
;; until 300 ms have been spent (at least the stated count, at most 400), so a cheap loop is timed after the JIT
;; has seen it and an op that takes seconds is warmed once.
;; A measurement instrument: it runs unchanged on the baseline export and on the working tree, so two logs compare.
;; Usage: jvm-run.sh <tree> bench_flat.clj [corpus ...] [fast] [deliver]
;;   corpora: p1 records messages map vec (default: p1 records messages)
;;   fast     skip the operations that take seconds at the baseline (pack, digest walk, =, full decode)
;;   deliver  also time freeze/deliver-flat (what a deref hands out) — a single run; 45 s at the baseline
(require '[eve.flat.chunk :as chunk]
         '[eve.flat.check :as check]
         '[eve.flat.column :as column]
         '[eve.flat.freeze :as freeze]
         '[eve.flat.corpora :as corpora]
         '[eve.deftype-proto.data :as d])
(import '[eve.flat.chunk Ctx])

(set! *warn-on-reflection* false)
(def sink (volatile! nil))

(def flags (set (filter #{"fast" "deliver"} *command-line-args*)))
(def fast? (contains? flags "fast"))
(def deliver? (contains? flags "deliver"))

(defn min-ns
  "Minimum wall nanoseconds of (f) over runs, after warm-up: at least warm unmeasured runs, then more until
   300 ms of warm-up have been spent (400 runs at most)."
  ^long [warm runs f]
  (let [t-start (System/nanoTime)]
    (loop [i 0]
      (when (or (< i warm)
                (and (< i 400) (< (- (System/nanoTime) t-start) 300000000)))
        (vreset! sink (f))
        (recur (inc i)))))
  (loop [i 0 best Long/MAX_VALUE]
    (if (== i runs) best
        (let [t0 (System/nanoTime) r (f) dt (- (System/nanoTime) t0)]
          (vreset! sink r)
          (recur (inc i) (min best dt))))))

(defn line [corpus op v unit & more]
  (println (str "BENCH " corpus " | " op " | " (if (float? v) (format (if (< (double v) 10.0) "%.3f" "%.1f") (double v)) v) " " unit
                (when (seq more) (str " | " (apply str (interpose " " more))))))
  (flush))

(defn per [^long total-ns ^long n] (/ (double total-ns) (double n)))

(defn try-op [corpus op thunk]
  (try (thunk)
       (catch Throwable t
         (line corpus op "REFUSED" "" (.getName (class t)) (pr-str (ex-data t))
               (subs (str (.getMessage t)) 0 (min 110 (count (str (.getMessage t)))))))))

(defn column-batch
  "The eve.flat.column batch over a packed chunk's BATCH root: the column door, reading the same bytes."
  [h]
  (let [^Ctx ctx (chunk/handle-ctx h) off (chunk/handle-off h)
        b (.-b ctx) syms (.-syms ctx) shapes (.-shapes ctx) wide? (.-wide? ctx)]
    (column/open-batch b off {:bytes b :sym (fn [c] (nth syms c)) :code (zipmap syms (range))
                              :shape (fn [i] (:ks (nth shapes i)))
                              :node (fn [o] ((var-get #'chunk/read-value) ctx o)) :wide? wide?})))

(defn bench-rows
  "A vector of uniform maps: recs. num-key names a numeric field, kw-pred a [key value] filter or nil."
  [corpus recs num-key]
  (let [n (count recs)
        bytes (chunk/chunk-bytes (chunk/pack recs))
        f (chunk/open bytes)
        mid (quot n 2)]
    (line corpus "rows" n "rows" "root" (.getSimpleName (class f)))
    (line corpus "packed bytes" (alength ^bytes bytes) "B" (format "%.2f B/row" (/ (double (alength ^bytes bytes)) n)))
    ;; --- writers and doors
    (when-not fast? (line corpus "pack (value -> handle)" (/ (min-ns 1 5 #(chunk/pack recs)) 1e6) "ms"))
    (line corpus "open (bytes -> handle, trusted door)" (/ (min-ns 3 5 #(chunk/open bytes)) 1e3) "us")
    (try-op corpus "open-checked (eve.flat.check, untrusted door)"
            #(line corpus "open-checked (eve.flat.check, untrusted door)"
                   (/ (min-ns 1 5 (fn [] (check/open-checked bytes))) 1e6) "ms"))
    (try-op corpus "chunk/open-checked (header door)"
            #(line corpus "chunk/open-checked (header door)" (/ (min-ns 3 5 (fn [] (chunk/open-checked bytes))) 1e3) "us"))
    ;; --- point reads
    (line corpus "count" (per (min-ns 3 5 #(loop [i 0 a 0] (if (< i 100000) (recur (inc i) (+ a (count f))) a))) 100000) "ns/op")
    (line corpus "(nth f i) alone, every row" (per (min-ns 3 5 #(loop [i 0 a nil] (if (< i n) (recur (inc i) (nth f i)) a))) n) "ns/op")
    (let [row (nth f mid) hrow (nth recs mid)]
      (line corpus (str "(" num-key " row) on a held row") (per (min-ns 3 5 #(loop [i 0 a 0.0] (if (< i 200000) (recur (inc i) (+ a (double (num-key row)))) a))) 200000) "ns/op")
      (line corpus (str "(" num-key " row) on a held HEAP map") (per (min-ns 3 5 #(loop [i 0 a 0.0] (if (< i 200000) (recur (inc i) (+ a (double (num-key hrow)))) a))) 200000) "ns/op")
      (line corpus "(count row) held row" (per (min-ns 3 5 #(loop [i 0 a 0] (if (< i 100000) (recur (inc i) (+ a (count row))) a))) 100000) "ns/op")
      (line corpus "(seq row) -> realized entries, held row" (per (min-ns 3 5 #(loop [i 0 a 0] (if (< i 20000) (recur (inc i) (+ a (count (doall (seq row))))) a))) 20000) "ns/op")
      (line corpus "(hash row), fresh row each" (per (min-ns 2 5 #(loop [i 0 a 0] (if (< i 2000) (recur (inc i) (+ a (hash (nth f i)))) a))) 2000) "ns/op")
      (line corpus "(unpack row) one row -> plain map" (per (min-ns 2 5 #(loop [i 0 a nil] (if (< i 2000) (recur (inc i) (chunk/unpack (nth f i))) a))) 2000) "ns/op"))
    ;; --- scans
    (let [scan-nth (fn [v] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (num-key (nth v i))))) s)))
          scan-red (fn [v] (reduce (fn [a row] (+ a (double (num-key row)))) 0.0 v))
          want (scan-nth recs)]
      (line corpus "scan: heap vector of maps, (key (nth v i))" (per (min-ns 3 5 #(scan-nth recs)) n) "ns/row")
      (line corpus "scan: flat row handles, (key (nth f i))" (per (min-ns 3 5 #(scan-nth f)) n) "ns/row" "sum-ok" (== want (scan-nth f)))
      (line corpus "scan: flat row handles, reduce over the handle" (per (min-ns 3 5 #(scan-red f)) n) "ns/row" "sum-ok" (== want (scan-red f)))
      ;; the chunk's own parsed column (the reader the row handles sit on), without a handle per row
      (let [^Ctx ctx (chunk/handle-ctx f) off (chunk/handle-off f)
            bp ((var-get #'chunk/batch-parts) ctx off)
            ks (:ks (nth (.-shapes ctx) (:shape bp)))
            ci (.indexOf ^java.util.List (vec ks) num-key)
            col (nth @(:cols bp) ci)
            col-at (var-get #'chunk/col-at)
            row-lookup (var-get #'chunk/row-lookup)
            row-handle (var-get #'chunk/row-handle)
            batch-parts (var-get #'chunk/batch-parts)
            scan-col (fn [] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (col-at ctx col i)))) s)))]
        (line corpus "column kind of the numeric field" (:kind col) "kind" "fields" (pr-str ks))
        (line corpus "scan: chunk col-at over the parsed column (no row handle)" (per (min-ns 3 5 scan-col) n) "ns/row" "sum-ok" (== want (scan-col)))
        (line corpus "part: batch-parts memo lookup" (per (min-ns 3 5 #(loop [i 0 a nil] (if (< i n) (recur (inc i) (batch-parts ctx off)) a))) n) "ns/op")
        (line corpus "part: row-handle construction" (per (min-ns 3 5 #(loop [i 0 a nil] (if (< i n) (recur (inc i) (row-handle ctx off i)) a))) n) "ns/op")
        (line corpus "part: row-lookup (no handle; key scan + col-at)" (per (min-ns 3 5 #(loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (row-lookup ctx off i num-key nil)))) s))) n) "ns/op"))
      ;; the column door (eve.flat.column) over the same bytes
      (try-op corpus "column door"
              #(let [bt (column-batch f)
                     ci (.indexOf ^java.util.List (vec (:ks bt)) num-key)
                     col (nth (:cols bt) ci)
                     ref-scan (fn [] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (column/col-ref col i)))) s)))]
                 (line corpus "column door: open-batch over the chunk" (/ (min-ns 3 5 (fn [] (column-batch f))) 1e3) "us")
                 (line corpus "column door: scan-sum" (per (min-ns 3 5 (fn [] (column/scan-sum col))) n) "ns/row" "sum-ok" (== want (double (column/scan-sum col))))
                 (line corpus "column door: col-ref per row" (per (min-ns 3 5 ref-scan) n) "ns/row" "sum-ok" (== want (ref-scan)))
                 (line corpus "column door: batch-row (one plain map)" (per (min-ns 2 5 (fn [] (loop [i 0 a nil] (if (< i 2000) (recur (inc i) (column/batch-row bt i)) a)))) 2000) "ns/op"))))
    ;; --- hash, equality, digest
    (line corpus "hash: fresh handle (root recipe latch)" (per (min-ns 3 5 #(loop [i 0 a 0] (if (< i 1000) (recur (inc i) (+ a (hash (chunk/open bytes)))) a))) 1000) "ns/op" "incl open")
    (when-not fast?
      (line corpus "hash: full walk (node-hasheq*)" (/ (min-ns 1 5 #(let [^Ctx ctx (chunk/handle-ctx f)] ((var-get #'chunk/node-hasheq*) ctx (.-root ctx)))) 1e6) "ms"
            "= plain hash" (== (hash recs) (long (let [^Ctx ctx (chunk/handle-ctx f)] ((var-get #'chunk/node-hasheq*) ctx (.-root ctx))))))
      (line corpus "digest: full walk (flat-emit + SHA-256), recipe bypassed"
            (/ (min-ns 1 5 #(let [^Ctx ctx (chunk/handle-ctx f)
                                 out ((var-get #'chunk/buf) 0 256)]
                             (chunk/flat-emit! ctx (.-root ctx) out)
                             ((var-get #'chunk/sha-vec) ((var-get #'chunk/buf-bytes-out) out)))) 1e6) "ms"))
    (let [f2 (chunk/open (java.util.Arrays/copyOf ^bytes bytes (alength ^bytes bytes)))]
      (line corpus "=: handle vs handle (two opens of equal bytes)" (/ (min-ns 3 5 #(= f f2)) 1e3) "us" "true?" (= f f2))
      (when-not fast?
        (line corpus "=: (= flat plain)" (/ (min-ns 1 5 #(= f recs)) 1e6) "ms" "true?" (= f recs))
        (line corpus "=: (= plain flat)" (/ (min-ns 1 5 #(= recs f)) 1e6) "ms" "true?" (= recs f))))
    ;; --- full decode
    (when-not fast?
      (line corpus "full decode: chunk/unpack" (/ (min-ns 1 5 #(chunk/unpack f)) 1e6) "ms" (format "%.0f ns/row" (per (min-ns 0 1 #(chunk/unpack f)) n)))
      (line corpus "full decode: freeze/plain-of" (/ (min-ns 1 5 #(freeze/plain-of f)) 1e6) "ms"))
    ;; --- the deref delivery shape: pack-all (<= 64 KiB chunks) under one spanning handle
    (when deliver?
      (try-op corpus "deliver-flat"
              #(let [t0 (System/nanoTime)
                     dv (freeze/deliver-flat recs)
                     dt (- (System/nanoTime) t0)
                     scan-nth (fn [v] (loop [i 0 s 0.0] (if (< i n) (recur (inc i) (+ s (double (num-key (nth v i))))) s)))]
                 (line corpus "deliver-flat (what a deref hands out), SINGLE run" (/ dt 1e6) "ms" "class" (.getSimpleName (class dv)))
                 (line corpus "scan: delivered value, (key (nth d i))" (per (min-ns 3 5 (fn [] (scan-nth dv))) n) "ns/row" "sum-ok" (== (scan-nth recs) (scan-nth dv)))
                 (line corpus "full decode: eve->clj of the delivered value" (/ (min-ns 1 5 (fn [] (d/eve->clj dv))) 1e6) "ms"))))))

(defn bench-messages [corpus msgs]
  (let [n (count msgs)
        bytes (chunk/chunk-bytes (chunk/pack msgs))
        f (chunk/open bytes)]
    (line corpus "rows" n "rows" "root" (.getSimpleName (class f)))
    (line corpus "packed bytes" (alength ^bytes bytes) "B" (format "%.2f B/row" (/ (double (alength ^bytes bytes)) n)))
    (when-not fast? (line corpus "pack (value -> handle)" (/ (min-ns 1 5 #(chunk/pack msgs)) 1e6) "ms"))
    (line corpus "open (bytes -> handle, trusted door)" (/ (min-ns 3 5 #(chunk/open bytes)) 1e3) "us")
    (try-op corpus "open-checked (eve.flat.check, untrusted door)"
            #(line corpus "open-checked (eve.flat.check, untrusted door)" (/ (min-ns 1 5 (fn [] (check/open-checked bytes))) 1e6) "ms"))
    (let [nav (fn [v] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (long (:id (:author (nth v i)))))) a)))
          txt (fn [v] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (count (:text (nth v i))))) a)))
          rct (fn [v] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (count (:reactions (nth v i))))) a)))
          ts (fn [v] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (long (:ts (nth v i))))) a)))]
      (doseq [[nm g] [["(:ts (nth v i)) scalar column" ts] ["(:id (:author (nth v i))) nested struct" nav]
                      ["(count (:text (nth v i))) string" txt] ["(count (:reactions (nth v i))) nested vector" rct]]]
        (line corpus (str "heap: " nm) (per (min-ns 3 5 #(g msgs)) n) "ns/row")
        (line corpus (str "flat: " nm) (per (min-ns 2 5 #(g f)) n) "ns/row" "same" (= (g msgs) (g f)))))
    (when-not fast?
      (line corpus "hash: full walk (node-hasheq*)" (/ (min-ns 1 5 #(let [^Ctx ctx (chunk/handle-ctx f)] ((var-get #'chunk/node-hasheq*) ctx (.-root ctx)))) 1e6) "ms")
      (line corpus "=: (= flat plain)" (/ (min-ns 1 5 #(= f msgs)) 1e6) "ms" "true?" (= f msgs))
      (line corpus "=: (= plain flat)" (/ (min-ns 1 5 #(= msgs f)) 1e6) "ms" "true?" (= msgs f))
      (line corpus "full decode: chunk/unpack" (/ (min-ns 1 5 #(chunk/unpack f)) 1e6) "ms"))))

(defn bench-map [corpus m]
  (let [n (count m)
        bytes (chunk/chunk-bytes (chunk/pack m))
        f (chunk/open bytes)]
    (line corpus "entries" n "entries" "root" (.getSimpleName (class f)))
    (line corpus "packed bytes" (alength ^bytes bytes) "B" (format "%.2f B/entry" (/ (double (alength ^bytes bytes)) n)))
    (when-not fast? (line corpus "pack (value -> handle)" (/ (min-ns 1 5 #(chunk/pack m)) 1e6) "ms"))
    (line corpus "(get f k), 200 keys spread over the map" (per (min-ns 1 5 #(loop [i 0 a 0] (if (< i 200) (recur (inc i) (+ a (long (get f (* i 50))))) a))) 200) "ns/op")
    (line corpus "heap (get m k)" (per (min-ns 3 5 #(loop [i 0 a 0] (if (< i 200) (recur (inc i) (+ a (long (get m (* i 50))))) a))) 200) "ns/op")
    (line corpus "(count f)" (per (min-ns 1 5 #(loop [i 0 a 0] (if (< i 20) (recur (inc i) (+ a (count f))) a))) 20) "ns/op")
    (when-not fast? (line corpus "full decode: chunk/unpack" (/ (min-ns 1 5 #(chunk/unpack f)) 1e6) "ms"))))

(defn bench-vec [corpus v]
  (let [n (count v)
        bytes (chunk/chunk-bytes (chunk/pack v))
        f (chunk/open bytes)
        scan (fn [x] (loop [i 0 a 0] (if (< i n) (recur (inc i) (+ a (long (nth x i)))) a)))]
    (line corpus "elements" n "elements" "root" (.getSimpleName (class f)))
    (line corpus "packed bytes" (alength ^bytes bytes) "B" (format "%.2f B/element" (/ (double (alength ^bytes bytes)) n)))
    (when-not fast? (line corpus "pack (value -> handle)" (/ (min-ns 1 5 #(chunk/pack v)) 1e6) "ms"))
    (line corpus "heap: (nth v i) scan" (per (min-ns 3 5 #(scan v)) n) "ns/element")
    (line corpus "flat: (nth f i) scan" (per (min-ns 2 5 #(scan f)) n) "ns/element" "same" (= (scan v) (scan f)))
    (line corpus "flat: reduce + over the handle" (per (min-ns 2 5 #(reduce + 0 f)) n) "ns/element")
    (when-not fast? (line corpus "full decode: chunk/unpack" (/ (min-ns 1 5 #(chunk/unpack f)) 1e6) "ms"))))

(let [want (set (or (seq (remove #{"fast" "deliver"} *command-line-args*)) ["p1" "records" "messages"]))]
  (println "BENCH v2 java" (System/getProperty "java.version") "clojure" (clojure-version) "corpora" (pr-str (sort want)) "flags" (pr-str (sort flags)))
  (when (want "p1")
    (bench-rows "p1-10k" (mapv (fn [i] {:id i :name "station" :score (* 1.5 i) :active true}) (range 10000)) :score))
  (when (want "records")
    (bench-rows "records-10k" (corpora/build :records-10k 10000) :score))
  (when (want "messages")
    (bench-messages "messages-5k" (corpora/build :messages-5k 5000)))
  (when (want "map")
    (bench-map "map-10k" (corpora/build :map-10k 10000)))
  (when (want "vec")
    (bench-vec "vec-100k" (corpora/build :vec-100k 100000))))
(shutdown-agents)
(System/exit 0)
