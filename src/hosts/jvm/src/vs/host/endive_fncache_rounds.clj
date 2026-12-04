(ns vs.host.endive-fncache-rounds
  "Track A's alternating bench driver for the function cache: n rounds of fresh JVMs, stock endive 1.2.0 against our
   build (src/hosts/jvm/endive-patch/), each run one vs.host.endive-fncache-bench process. Odd rounds run stock first,
   even rounds ours first; even rounds also run the cells in reverse order, so no cell always comes first. Prints a summary (medians, sorted samples) and every raw run, with the 1-minute load.

     java -cp <any clojure cp> clojure.main -m vs.host.endive-fncache-rounds <n> <work-dir> <stock-cp-file> <patched-cp-file> \\
          <fib.wasm> <fib_edit.wasm> <mini.wasm> [--java <java>] [--jvm-opt <opt>]...

   Cells (patched --fn dir: an empty dir for cold, else a copy of what one fib compile stored):
     cold      fib, nothing cached                       cold-off  fib on our build with the function cache off
     mini      mini-core after fib (a new program)       edit      fib_edit after fib (a one-function edit)
     seen      fib after fib, whole-module cache missing blob      a whole-module hit (each build's own blob)
   --ab: both classpaths are our builds (an A/B of two of them): the first gets the same arguments as the second,
   and each primes its own cache dir for the cells that start from one (the builds' keys can differ).
   <work-dir> must not exist; it is created and deleted (that exact directory) at the end."
  (:require [clojure.edn :as edn]
            [clojure.string :as str])
  (:import [java.io File]
           [java.lang.management ManagementFactory]
           [java.nio.file Files Path StandardCopyOption LinkOption]))

(defn- p ^Path [^String s] (Path/of s (into-array String [])))

(defn- load1 [] (format "%.2f" (.getSystemLoadAverage (ManagementFactory/getOperatingSystemMXBean))))

(defn- run! [java opts cp & args]
  (let [argv (vec (concat [java "-Xss64m"] opts ["-cp" cp "clojure.main" "-m" "vs.host.endive-fncache-bench"] args))
        pr (-> (ProcessBuilder. ^java.util.List argv) (.redirectErrorStream true) (.start))
        out (slurp (.getInputStream pr))
        code (.waitFor pr)
        line (last (filter #(str/starts-with? % "{") (str/split-lines out)))]
    (if (and (zero? code) line)
      (edn/read-string line)
      (throw (ex-info (str "bench run failed (exit " code "): " out) {:argv argv})))))

(defn- copy-tree! [^String from ^String to]
  (let [f (p from)]
    (with-open [s (Files/walk f (make-array java.nio.file.FileVisitOption 0))]
      (doseq [^Path x (iterator-seq (.iterator s))]
        (let [t (.resolve (p to) (.relativize f x))]
          (if (Files/isDirectory x (make-array LinkOption 0))
            (Files/createDirectories t (make-array java.nio.file.attribute.FileAttribute 0))
            (Files/copy x t ^"[Ljava.nio.file.CopyOption;" (into-array java.nio.file.CopyOption [StandardCopyOption/REPLACE_EXISTING]))))))))

(defn- delete-tree! [^String dir]
  (let [d (p dir)]
    (when (Files/exists d (make-array LinkOption 0))
      (with-open [s (Files/walk d (make-array java.nio.file.FileVisitOption 0))]
        (doseq [^Path x (reverse (vec (iterator-seq (.iterator s))))] (Files/delete x))))))

(defn- median [xs] (let [v (vec (sort xs)) n (count v)] (if (odd? n) (v (quot n 2)) (quot (+ (v (dec (quot n 2))) (v (quot n 2))) 2))))

(defn -main [n work stock-cp-file patched-cp-file fib edit mini & more]
  (let [o (loop [[a b & r] more o {:java "java" :opts []}]
            (cond (nil? a) o
                  (= a "--ab") (recur (cons b r) (assoc o :ab true))
                  (= a "--java") (recur r (assoc o :java b))
                  (= a "--jvm-opt") (recur r (update o :opts conj b))
                  :else (throw (ex-info (str "unknown option " a) {}))))
        {:keys [java opts]} o
        n (parse-long n)
        scp (str/trim (slurp stock-cp-file))
        pcp (str/trim (slurp patched-cp-file))
        _ (when (.exists (File. ^String work)) (throw (ex-info (str work " exists") {})))
        _ (.mkdirs (File. ^String work))
        primed (str work "/primed")
        sblob (str work "/stock.blob")
        pblob (str work "/patched.blob")
        sprimed (str work "/primed-a")
        _ (run! java opts pcp fib "--fn" primed "--no-run")
        _ (when (:ab o) (run! java opts scp fib "--fn" sprimed "--no-run")) ; each build primes its own (their keys differ)
        _ (run! java opts scp fib "--save-blob" sblob "--no-run")
        _ (run! java opts pcp fib "--save-blob" pblob "--no-run")
        side (atom :patched)
        fresh (fn [tag] (let [d (str work "/fn-" tag)] (delete-tree! d) (if (= tag "cold") (.mkdirs (File. d)) (copy-tree! (if (= @side :stock) sprimed primed) d)) d))
        cells [["cold" {:stock [fib] :patched (fn [] [fib "--fn" (fresh "cold")])}]
               ["cold-off" {:stock [fib] :patched (fn [] [fib])}]
               ["mini" {:stock [mini] :patched (fn [] [mini "--fn" (fresh "mini")])}]
               ["edit" {:stock [edit] :patched (fn [] [edit "--fn" (fresh "edit")])}]
               ["seen" {:stock [fib] :patched (fn [] [fib "--fn" (fresh "seen")])}]
               ["blob" {:stock [fib "--blob" sblob] :patched (fn [] [fib "--blob" pblob])}]]
        rows (atom [])]
    (doseq [r (range 1 (inc n)) [cell {:keys [stock patched]}] (if (odd? r) cells (reverse cells)) ; no cell always first
            impl (if (odd? r) [:stock :patched] [:patched :stock])]
      (let [ld (load1)
            args (if (= impl :stock) stock (patched))
            args (if (and (:ab o) (= impl :stock)) (do (reset! side :stock) (try (patched) (finally (reset! side :patched)))) args)
            res (apply run! java opts (if (= impl :stock) scp pcp) args)]
        (when-not (#{"196418\n" ":mini.core/ok\n"} (:stdout res))
          (throw (ex-info (str "wrong output " (pr-str (:stdout res))) {:res res})))
        (swap! rows conj {:round r :cell cell :impl impl :load ld :res res})
        (binding [*out* *err*] (println r cell (name impl) "load" ld "compile-ms" (:compile-ms res)))))
    (println (str "endive function cache: stock run.endive/compiler 1.2.0 vs our build, n=" n " per cell, fresh JVM per run,"))
    (println (str "alternating (odd rounds stock first, and the cells in reverse order). java " java " " (str/join " " opts) " ; "
                  (System/getProperty "java.version") " driver JVM"))
    (println "compile-ms medians (sorted samples); compile-cpu-ms medians in brackets")
    (doseq [[cell _] cells]
      (let [pick (fn [impl k] (map (comp k :res) (filter #(and (= cell (:cell %)) (= impl (:impl %))) @rows)))
            s (pick :stock :compile-ms) q (pick :patched :compile-ms)
            ms (median s) mq (median q)]
        (println (format "  %-8s stock %5d [%5d]  patched %5d [%5d]  %+d%%" cell ms (median (pick :stock :compile-cpu-ms))
                         mq (median (pick :patched :compile-cpu-ms)) (Math/round (* 100.0 (/ (- mq ms) (double ms))))))
        (println "           stock  " (vec (sort s)))
        (println "           patched" (vec (sort q)))))
    (println "raw runs (round cell impl load compile-ms compile-cpu-ms run-ms fn stdout):")
    (doseq [{:keys [round cell impl load res]} @rows]
      (println round cell (name impl) (str "load=" load) (:compile-ms res) (:compile-cpu-ms res) (:run-ms res)
               (pr-str (:fn res)) (pr-str (:stdout res))))
    (delete-tree! work)
    (shutdown-agents)))
