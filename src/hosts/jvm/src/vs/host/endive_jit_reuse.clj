(ns vs.host.endive-jit-reuse
  "Track A's probe for a per-function compile cache on endive's JIT (run.endive 1.2.0, MachineFactoryCompiler), as
   published: what endive's public API lets a cache reuse across two programs. One JVM; no runner but endive.

     java -Xss64m -cp <the :endive-jit classpath> clojure.main -m vs.host.endive-jit-reuse <a.wasm> <b.wasm> [--n 9]

   Prints, in order:
   - :classes, for the default chunking and for one function per class (withMaxFunctionsPerClass 1): the class files
     endive's Cache receives for a and b, and how many are byte-identical by name (what a class-level cache could
     reuse);
   - :subset, endive compiling b with every function whose body equals a's (same index) marked interpreted
     (withInterpretedFunctions, the only public way to compile part of a module), and with the first 1000 / 3000 of
     them: the ms, or the exception's class;
   - n rounds rotating fib-cold, mini-cold, fib-hit, mini-hit: a cold compile, and a hit that loads the whole-module
     blob endive's Cache stored (endive's own key, the module digest), in ms."
  (:import [run.endive.compiler Cache MachineFactoryCompiler MachineFactoryCompiler$Builder]
           [run.endive.wasm Parser WasmModule]
           [java.io ByteArrayInputStream]
           [java.nio.file Files Path]
           [java.util.jar JarInputStream]))

(set! *warn-on-reflection* true)

(defn- rd ^bytes [^String p] (Files/readAllBytes (Path/of p (into-array String []))))
(defn- load-avg [] (first (.split (Files/readString (Path/of "/proc/loadavg" (into-array String []))) " ")))
(defn- ms [^long t0] (Math/round (/ (- (System/nanoTime) t0) 1e6)))

(defn- compile!
  "endive compiles m (blob: what the Cache's get returns, nil = a miss) -> [ms stored-blob]"
  [^WasmModule m blob {:keys [per-class interpreted]}]
  (let [store (atom nil)
        c (reify Cache (get [_ _] blob) (putIfAbsent [_ _ b] (reset! store b)))
        t0 (System/nanoTime)
        ^MachineFactoryCompiler$Builder b (cond-> (.withCache (MachineFactoryCompiler/builder m) c)
                                            per-class (.withMaxFunctionsPerClass (int per-class))
                                            interpreted (.withInterpretedFunctions (java.util.HashSet. ^java.util.Collection interpreted)))]
    (.compile b)
    [(ms t0) @store]))

(defn- entries [^bytes blob]
  (with-open [j (JarInputStream. (ByteArrayInputStream. blob))]
    (loop [out (sorted-map)]
      (if-let [e (.getNextJarEntry j)] (recur (assoc out (.getName e) (.readAllBytes j))) out))))

(defn- identical-classes [ma mb opts]
  (let [[ca ba] (compile! ma nil opts) [cb bb] (compile! mb nil opts)
        ea (entries ba) eb (entries bb)]
    {:compile-ms [ca cb] :blob-bytes [(alength ^bytes ba) (alength ^bytes bb)] :classes [(count ea) (count eb)]
     :identical (count (filter (fn [[k v]] (when-let [w (get eb k)] (java.util.Arrays/equals ^bytes v ^bytes w))) ea))}))

(defn- rd-uleb [^bytes b ^long p]
  (loop [p p shift 0 v 0]
    (let [x (bit-and (aget b p) 0xff) v (bit-or v (bit-shift-left (bit-and x 0x7f) shift))]
      (if (zero? (bit-and x 0x80)) [v (inc p)] (recur (inc p) (+ shift 7) v)))))

(defn- bodies-spans [^bytes b]
  (let [code (loop [p 8] (let [id (bit-and (aget b p) 0xff) [sz c] (rd-uleb b (inc p))]
                           (if (= id 10) c (recur (+ (long c) (long sz))))))
        [n p] (rd-uleb b code)]
    (loop [i 0 p (long p) out []]
      (if (== i (long n)) out
          (let [[sz q] (rd-uleb b p)] (recur (inc i) (+ (long q) (long sz)) (conj out [p (+ (long q) (long sz))])))))))

(defn- function-imports ^long [^WasmModule m]
  (long (count (filter (fn [k] (= "FUNCTION" (str (.importType (.getImport (.importSection m) (int k))))))
                       (range (.importCount (.importSection m)))))))

(defn -main [& args]
  (let [[a b & more] args o (apply hash-map more) n (parse-long (get o "--n" "9"))
        ba (rd a) bb (rd b) ma (Parser/parse ba) mb (Parser/parse bb)
        sa (bodies-spans ba) sb (bodies-spans bb) ni (function-imports mb)
        same (vec (for [i (range (count sb)) :when (< i (count sa))
                        :let [[s e] (nth sb i) [t f] (nth sa i)]
                        :when (java.util.Arrays/equals bb (int s) (int e) ba (int t) (int f))]
                    (int (+ i ni))))
        try-ms (fn [ks] (try (first (compile! mb nil {:interpreted ks})) (catch Throwable t (str (.getName (class t)) ": " (ex-message t)))))]
    (println (pr-str {:a a :b b :bodies (count sb) :unchanged (count same) :load (load-avg)}))
    (println (pr-str {:classes {:default (identical-classes ma mb {}) :one-per-class (identical-classes ma mb {:per-class 1})}
                      :load (load-avg)}))
    (println (pr-str {:subset {:interpret-1000 (try-ms (take 1000 same)) :interpret-3000 (try-ms (take 3000 same))
                               :interpret-unchanged (try-ms same)}
                      :load (load-avg)}))
    (let [[_ blob-a] (compile! ma nil {}) [_ blob-b] (compile! mb nil {})
          kinds [[:fib-cold ma nil] [:mini-cold mb nil] [:fib-hit ma blob-a] [:mini-hit mb blob-b]]]
      (println "load_start" (load-avg))
      (doseq [r (range n) [k m blob] (take 4 (drop r (cycle kinds)))]
        (println "round" (inc r) k (first (compile! m blob {})) "ms load" (load-avg)))
      (println "load_end" (load-avg)))
    (shutdown-agents)
    (System/exit 0)))
