(ns vs.host.endive-wasm-bench
  "Track A's in-process phase harness (John, 11:02 AM ET: 'one JVM, with parse, emit, wasmtime compile and run timed
   separately, and warm repeats so that changes of a few ms show'):

     clojure -M:endive-wasm-bench <in.wasm> [--levels 0,1,2] [--n 9] [--warm 2] [--no-run] [--receipt <r.edn>]

   One JVM. Round 0 is the COLD round (the first parse / emit / compile / run this JVM does, i.e. what a cache-miss
   run pays); then --warm untimed rounds; then --n timed rounds. Every round runs the phases in the same order —
   parse, emit at each level (over that round's parse), wasmtime compile of the highest level's bytes, serialize,
   deserialize, run (stdout to a temp file, checked equal across rounds) — so the phases alternate round by round.
   Per phase it reports cold ms and the warm rounds' median / min / max ms, and per level the emitted bytes' sha256
   (equal across rounds, or the harness fails). Prints the receipt EDN; exit 0, or 1 on a mismatch."
  (:require [clojure.string :as str]
            [vs.host.endive-wasm :as ew]
            [vs.host.endive-wasm-run :as wr]
            [vs.host.wasmtime :as w])
  (:import [java.nio.file Files Path]))

(set! *warn-on-reflection* true)

(defn- ms ^double [^long t0] (/ (- (System/nanoTime) t0) 1e6))

(defmacro ^:private timed [acc k & body]
  `(let [t0# (System/nanoTime) v# (do ~@body)] (swap! ~acc update ~k (fnil conj []) (ms t0#)) v#))

(defn- round
  "one round of every phase -> {:ms {phase ms} :sha {level sha} :out stdout}"
  [^bytes in levels engine run? out-file]
  (let [acc (atom {})
        m (timed acc :parse (ew/parse in))
        emitted (into {} (for [l levels] [l (timed acc (keyword (str "emit-O" l)) (:bytes (ew/emit-parsed in m l nil)))]))
        top (get emitted (apply max levels))
        module (timed acc :compile (wr/compile! engine top))
        ser (timed acc :serialize (wr/serialize module))
        module2 (timed acc :deserialize (wr/deserialize engine ser))
        rc (when run? (timed acc :run (wr/run-module! engine module2 [(str "bench")] out-file)))]
    (w/wasmtime_module_delete module) (w/wasmtime_module_delete module2)
    {:ms (update-vals @acc first)
     :sha (update-vals emitted wr/sha256-hex)
     :exit rc
     :out (when run? (slurp out-file))}))

(defn- stats [xs]
  (let [v (vec (sort xs)) n (count v)]
    {:median (nth v (quot n 2)) :min (first v) :max (peek v) :n n}))

(defn -main [& args]
  (let [[in & more] args
        o (loop [o {} [a & r] more]
            (cond (nil? a) o
                  (= a "--no-run") (recur (assoc o :no-run true) r)
                  :else (recur (assoc o a (first r)) (rest r))))
        levels (mapv parse-long (str/split (get o "--levels" "0,1,2") #","))
        n (parse-long (get o "--n" "9")) warm (parse-long (get o "--warm" "2"))
        run? (not (:no-run o))
        bytes (Files/readAllBytes (Path/of ^String in (into-array String [])))
        out-file (str (Files/createTempFile "vs-bench" ".out" (into-array java.nio.file.attribute.FileAttribute [])))
        engine (wr/engine)
        cold (round bytes levels engine run? out-file)
        _ (dotimes [_ warm] (round bytes levels engine run? out-file))
        rs (vec (repeatedly n #(round bytes levels engine run? out-file)))
        ok (every? #(and (= (:sha %) (:sha cold)) (= (:out %) (:out cold)) (= (:exit %) (:exit cold))) rs)
        rc {:in in :in-bytes (alength bytes) :levels levels :n n :warm-rounds warm
            :jvm (System/getProperty "java.vm.version") :backend-version ew/backend-version
            :load (str/trim (Files/readString (Path/of "/proc/loadavg" (into-array String []))))
            :cold (:ms cold)
            :warm (into (sorted-map) (for [k (keys (:ms cold))] [k (stats (map #(get-in % [:ms k]) rs))]))
            :sha (:sha cold) :exit (:exit cold) :stdout (:out cold) :consistent ok}]
    (Files/deleteIfExists (Path/of ^String out-file (into-array String [])))
    (println (pr-str rc))
    (when-let [f (get o "--receipt")] (spit f (str (pr-str rc) "\n")))
    (System/exit (if ok 0 1))))
