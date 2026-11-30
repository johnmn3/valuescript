(ns vs.host.endive-wasm-split
  "Track A's split probe, runner-neutral: how much of an emitted module a run can statically reach, and which function
   bodies two modules share (the numbers behind splitting a module so its cold bulk compiles later, and behind a
   per-function compile cache). No runner is involved: it reads and compares bytes.

     java -cp <the :endive-wasm-bench classpath> clojure.main -m vs.host.endive-wasm-split <in.wasm> [-O|-O2] [--changed-vs <other.wasm>]

   Static reach: from the exports and the start function along direct calls and ref.func; any reached call_indirect or
   call_ref adds every function an element segment names. With --changed-vs, the bodies of the emitted module that
   differ (same index) from the other module's emitted bodies — what a per-function cache would still compile for this
   module after compiling the other one."
  (:require [vs.host.endive-wasm :as ew])
  (:import [run.endive.wasm WasmModule]
           [run.endive.wasm.types OpCode Instruction FunctionBody Element Export ExternalType]
           [java.nio.file Files Path]))

(set! *warn-on-reflection* true)

(defn- rd-uleb [^bytes b ^long p]
  (loop [p p shift 0 v 0]
    (let [x (bit-and (aget b p) 0xff) v (bit-or v (bit-shift-left (bit-and x 0x7f) shift))]
      (if (zero? (bit-and x 0x80)) [v (inc p)] (recur (inc p) (+ shift 7) v)))))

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

(defn- emitted ^bytes [^String p level]
  (:bytes (ew/emit (Files/readAllBytes (Path/of p (into-array String []))) level)))

(defn shared-bodies
  "the code indices of a whose body differs (same index) from b's, and their byte count"
  [^bytes a ^bytes b]
  (let [sa (bodies-spans a) sb (bodies-spans b)
        changed (vec (remove (fn [i] (and (< (long i) (count sb))
                                          (let [[s e] (nth sa i) [t f] (nth sb i)]
                                            (java.util.Arrays/equals a (int s) (int e) b (int t) (int f)))))
                             (range (count sa))))]
    {:bodies (count sa) :changed (count changed)
     :changed-bytes (reduce + (map (fn [i] (let [[s e] (nth sa i)] (- (long e) (long s)))) changed))
     :changed-indices changed}))

(defn -main [& args]
  (let [level (cond (some #{"-O2"} args) 2 (some #{"-O"} args) 1 :else 0)
        [in & more] (remove #{"-O" "-O2"} args) o (apply hash-map more)
        out (emitted in level)
        ^WasmModule m (ew/parse out)
        {:keys [reached indirect elements defined]} (reach m)
        spans (bodies-spans out)
        size (fn [ks] (reduce + (map (fn [i] (let [[s e] (nth spans i)] (- (long e) (long s)))) ks)))
        other (when-let [p (get o "--changed-vs")] (emitted p level))]
    (println (pr-str (cond-> {:in in :level level :defined defined :reached (count reached) :indirect-reached indirect
                              :element-functions elements
                              :code-bytes (size (range (count spans))) :reached-bytes (size reached)}
                       other (assoc :changed-vs (dissoc (shared-bodies out other) :changed-indices)))))
    (shutdown-agents)
    (System/exit 0)))
