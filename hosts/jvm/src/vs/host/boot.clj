(ns vs.host.boot
  "The hosts' launcher with THE PRE-CACHE: a host namespace runs from Clojure class files compiled ahead of time instead
   of compiling its source at every start (MEASURED 2026-11-30 11:12 AM ET, box grok-bot-vm-524857728: `clojure -M -e nil`
   0.55 s; requiring vs.host.endive-wasm-run from source 2.1-3.1 s).

     clojure -M:<alias>  →  -m vs.host.boot <host ns> [args…]

   The classes live in hosts/jvm/.work/classes (on each host alias's :extra-paths; $VS_HOST_CLASSES moves them). A run
   whose classes are missing or older than any source under src/ compiles them first — the pre-cache event — into a
   directory of its own and renames each file into place, so concurrent runs never read a half-written class; every
   later run loads the class files (Clojure's load prefers a class newer than its source). Then the namespace's -main.
   It decides nothing a program means."
  (:require [clojure.java.io :as io])
  (:import [java.nio.file Files StandardCopyOption]
           [java.lang ProcessHandle]))

(defn classes-dir ^java.io.File [] (io/file (or (System/getenv "VS_HOST_CLASSES") ".work/classes")))

(defn- newest-source ^long []
  (reduce max 0 (map (fn [^java.io.File f] (.lastModified f))
                     (filter (fn [^java.io.File f] (.isFile f)) (file-seq (io/file "src"))))))

(defn- init-class ^java.io.File [dir ns-sym]
  (io/file dir (str (.replace (clojure.lang.Compiler/munge (str ns-sym)) "." "/") "__init.class")))

(defn stale?
  "are ns-sym's classes missing, or older than a source?"
  [ns-sym]
  (let [c (init-class (classes-dir) ns-sym)]
    (or (not (.exists c)) (< (.lastModified c) (newest-source)))))

(defn precompile!
  "compile the namespaces in ns-syms (and the host namespaces they load from source) into a private directory, then rename every class
   file into the classes directory -> the number of class files placed"
  [ns-syms]
  (let [dir (classes-dir)
        tmp (io/file (str (.getPath dir) ".tmp-" (.pid (ProcessHandle/current))))]
    (.mkdirs tmp) (.mkdirs dir)
    (binding [*compile-path* (.getPath tmp) *compile-files* true]
      (doseq [n ns-syms] (require n :reload-all)))
    (let [base (.toPath tmp)
          files (filter (fn [^java.io.File f] (.isFile f)) (file-seq tmp))]
      (doseq [^java.io.File f files]
        (let [dst (.resolve (.toPath dir) (.relativize base (.toPath f)))]
          (Files/createDirectories (.getParent dst) (into-array java.nio.file.attribute.FileAttribute []))
          (Files/move (.toPath f) dst (into-array java.nio.file.CopyOption [StandardCopyOption/ATOMIC_MOVE StandardCopyOption/REPLACE_EXISTING]))))
      (doseq [^java.io.File f (reverse (file-seq tmp))] (.delete f))
      (count files))))

(defn -main
  "[--also <ns>]… <ns> [args…]: --also names a namespace the target loads at run time (requiring-resolve), pre-cached with it"
  [& argv]
  (let [[also [target & args]] (loop [also [] [a b & more :as v] argv]
                                 (if (= a "--also") (recur (conj also (symbol b)) more) [also v]))
        ns-sym (symbol target)
        all (conj also ns-sym)]
    (if (some stale? all)
      (let [t0 (System/nanoTime) n (precompile! all)]
        (binding [*out* *err*]
          (println (format "vs.host.boot: pre-cached %s (%d class files, %.0f ms) in %s" target n
                           (/ (- (System/nanoTime) t0) 1e6) (.getPath (classes-dir))))))
      (require ns-sym))
    (apply (requiring-resolve (symbol target "-main")) args)))
