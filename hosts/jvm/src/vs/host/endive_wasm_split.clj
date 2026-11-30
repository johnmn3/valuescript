(ns vs.host.endive-wasm-split
  "Track A's split probe: how much of an emitted module a run can reach, and what wasmtime's compile costs for parts of
   it — the numbers behind splitting a module so its cold bulk compiles later, and behind a per-function compile cache
   (wasmtime 45 keeps Cranelift's incremental cache Rust-only: no C API).

     java -cp <the :endive-wasm-bench classpath> clojure.main -m vs.host.endive-wasm-split <in.wasm> [-O|-O2] [--n 5] [--changed-vs <other.wasm>]

   Static reach: from the exports and the start function along direct calls and ref.func; any reached call_indirect or
   call_ref adds every function an element segment names. Compile times are wasmtime's (this JVM's engine, the
   runner's settings) for: the whole emitted module; the module with every unreached body replaced by `unreachable`;
   and the module with ONE body kept (the largest) and every other body a stub — what recompiling one changed function
   would cost if every other function came from a per-function cache at the price of a stub. With --changed-vs, also
   :changed-only — keep just the bodies that differ (same index) from the other module's emitted bodies, i.e. what a
   per-function cache would still compile for this module after compiling the other one. Rounds alternate."
  (:require [vs.host.endive-wasm :as ew]
            [vs.host.endive-wasm-run :as wr])
  (:import [run.endive.wasm WasmModule]
           [run.endive.wasm.types OpCode Instruction FunctionBody Element Export ExternalType]
           [java.io ByteArrayOutputStream]
           [java.nio.file Files Path]))

(set! *warn-on-reflection* true)

(defn- rd-uleb [^bytes b ^long p]
  (loop [p p shift 0 v 0]
    (let [x (bit-and (aget b p) 0xff) v (bit-or v (bit-shift-left (bit-and x 0x7f) shift))]
      (if (zero? (bit-and x 0x80)) [v (inc p)] (recur (inc p) (+ shift 7) v)))))

(defn- uleb! [^ByteArrayOutputStream o ^long v]
  (loop [v v] (let [x (bit-and v 0x7f) v2 (unsigned-bit-shift-right v 7)]
                (if (zero? v2) (.write o (int x)) (do (.write o (int (bit-or x 0x80))) (recur v2))))))

(defn- sections [^bytes b]
  (loop [p 8 out []]
    (if (>= p (alength b)) out
        (let [id (bit-and (aget b p) 0xff) [sz c] (rd-uleb b (inc p))]
          (recur (+ (long c) (long sz)) (conj out [id c sz p]))))))

(defn- bodies-spans
  "[start end) of each code-section body of b, size prefix included"
  [^bytes b]
  (let [[_ c] (some #(when (= 10 (first %)) %) (sections b))
        [n p] (rd-uleb b c)]
    (loop [i 0 p (long p) out []]
      (if (== i (long n)) out
          (let [[sz q] (rd-uleb b p)] (recur (inc i) (+ (long q) (long sz)) (conj out [p (+ (long q) (long sz))])))))))

(defn- with-bodies
  "b with code body i kept when (keep? i), else `unreachable`"
  [^bytes b keep?]
  (let [spans (bodies-spans b) o (ByteArrayOutputStream.) co (ByteArrayOutputStream.)]
    (uleb! co (count spans))
    (doseq [[i [s e]] (map-indexed vector spans)]
      (if (keep? i) (.write co b (int s) (int (- (long e) (long s))))
          (.write co (byte-array [3 0 0 0x0b]) 0 4)))
    (.write o b 0 8)
    (doseq [[id c sz h] (sections b)]
      (if (= id 10)
        (do (.write o 10) (uleb! o (.size co)) (.writeTo co o))
        (.write o b (int h) (int (- (+ (long c) (long sz)) (long h))))))
    (.toByteArray o)))

(defn- function-imports ^long [^WasmModule m]
  (long (count (filter (fn [k] (= "FUNCTION" (str (.importType (.getImport (.importSection m) (int k)))))) (range (.importCount (.importSection m)))))))

(defn reach
  "the defined functions (code indices) reachable from the exports and the start function"
  [^WasmModule m]
  (let [nimp (function-imports m)
        ^"[Lrun.endive.wasm.types.FunctionBody;" bodies (.functionBodies (.codeSection m))
        n (alength bodies)
        elems (set (for [^Element e (.elements (.elementSection m)) ^java.util.List init (.initializers e)
                         ^Instruction x init :when (= OpCode/REF_FUNC (.opcode x))]
                     (aget (.operands x) 0)))
        roots (concat (for [i (range (.exportCount (.exportSection m))) :let [^Export x (.getExport (.exportSection m) (int i))]
                            :when (= ExternalType/FUNCTION (.exportType x))] (long (.index x)))
                      (when-let [s (.orElse (.startSection m) nil)] [(.startIndex ^run.endive.wasm.types.StartSection s)]))
        indirect #{OpCode/CALL_INDIRECT OpCode/RETURN_CALL_INDIRECT OpCode/CALL_REF OpCode/RETURN_CALL_REF}]
    (loop [todo (vec roots) seen #{} tables? false]
      (if (empty? todo)
        (let [seen (if tables? seen seen)] {:reached (set (keep #(let [c (- (long %) nimp)] (when (>= c 0) c)) seen)) :indirect tables? :elements (count elems) :defined n})
        (let [f (long (peek todo)) todo (pop todo)]
          (if (contains? seen f) (recur todo seen tables?)
              (let [seen (conj seen f) c (- f nimp)]
                (if (< c 0) (recur todo seen tables?)
                    (let [is (.instructions ^FunctionBody (aget bodies c))
                          direct (for [^Instruction x is :when (#{OpCode/CALL OpCode/RETURN_CALL OpCode/REF_FUNC} (.opcode x))] (aget (.operands x) 0))
                          ind (some (fn [^Instruction x] (indirect (.opcode x))) is)
                          more (concat direct (when (and ind (not tables?)) elems))]
                      (recur (into todo more) seen (or tables? (boolean ind))))))))))))

(defn- compile-ms [e ^bytes b]
  (let [t0 (System/nanoTime) _ (wr/compile! e b)] (/ (- (System/nanoTime) t0) 1e6)))

(defn- median [xs] (let [v (vec (sort xs))] (nth v (quot (count v) 2))))

(defn -main [& args]
  (let [level (cond (some #{"-O2"} args) 2 (some #{"-O"} args) 1 :else 0)
        [in & more] (remove #{"-O" "-O2"} args) o (apply hash-map more)
        n (parse-long (get o "--n" "5"))
        bytes (Files/readAllBytes (Path/of ^String in (into-array String [])))
        out (:bytes (ew/emit bytes level))
        ^WasmModule m (ew/parse out)
        {:keys [reached indirect elements defined]} (reach m)
        spans (bodies-spans out)
        size (fn [ks] (reduce + (map (fn [i] (let [[s e] (nth spans i)] (- (long e) (long s)))) ks)))
        largest (apply max-key (fn [i] (let [[s e] (nth spans i)] (- (long e) (long s)))) (range (count spans)))
        other (when-let [p (get o "--changed-vs")] (:bytes (ew/emit (Files/readAllBytes (Path/of ^String p (into-array String []))) level)))
        ospans (when other (bodies-spans other))
        body= (fn [i] (and (< (long i) (count ospans))
                           (let [[s e] (nth spans i) [os oe] (nth ospans i)]
                             (java.util.Arrays/equals ^bytes out (int s) (int e) ^bytes other (int os) (int oe)))))
        changed (when other (set (remove body= (range (count spans)))))
        variants (cond-> {:whole out :reached-only (with-bodies out #(contains? reached %)) :one-body (with-bodies out #(= % largest))
                  :all-stubs (with-bodies out (constantly false))}
                   other (assoc :changed-only (with-bodies out #(contains? changed %))))
        e (wr/engine)
        _ (doseq [[_ b] variants] (compile-ms e b))         ; a warm-up compile of each
        times (reduce (fn [acc r] (reduce (fn [acc [k b]] (update acc k (fnil conj []) (compile-ms e b)))
                                          acc (let [v (vec variants)] (take (count v) (drop (mod r (count v)) (cycle v))))))
                      {} (range n))]
    (println (pr-str {:in in :level level :defined defined :reached (count reached) :indirect-reached indirect
                      :element-functions elements
                      :code-bytes (size (range (count spans))) :reached-bytes (size reached)
                      :largest-body {:index largest :bytes (size [largest])}
                      :changed (when changed {:bodies (count changed) :bytes (size changed)})
                      :compile-ms (into (sorted-map) (for [[k v] times] [k {:median (median v) :all (mapv #(Math/round (double %)) v)}]))
                      :load (str (first (.split (Files/readString (Path/of "/proc/loadavg" (into-array String []))) " ")))}))
    (shutdown-agents)
    (System/exit 0)))
