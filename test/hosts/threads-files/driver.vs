(ns threads-files.driver
  "Threads that open files at the same time each have a file of their own (src/engine/aot/vs-load.c, the fd table).
   Run: bin/vs run test/hosts/threads-files/driver.vs

   The program is its own test: `vs run` gives it a worker thread a core, which `vs test` does not. Every thread writes
   files, reads each back at once, and at the end every file is read again. MEASURED before (2026-12-31, 4 cores, 6,000
   files): 12 of 12 runs threw a FileNotFoundException naming a file that could be opened, since two threads had taken one
   number for their two files; in a program that did not throw, one file was empty and its text stood at another's end."
  (:require [vs.main.fs :as fs]))

(def dir (str "build/threads-files-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn check! [what want got]
  (println (str (if (= want got) "ok   " "FAIL ") what (if (= want got) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= want got) (swap! bad inc)))
(def n 6000)
(defn file [i] (str dir "/f" i))
(defn text [i] (apply str (repeat (+ 1 (rem i 40)) (str "file-" i " "))))
(defn batch "the files of `is` that do not read back as they were written, each with what was wrong" [is]
  (vec (keep (fn [i] (try (spit (file i) (text i))
                          (when-not (= (slurp (file i)) (text i)) [i "another text"])
                          (catch Throwable e [i (ex-message e)])))
             is)))

(fs/mkdirs dir)
(let [wrong (vec (mapcat identity (doall (thread-pmap batch (vec (map vec (partition-all 50 (range n))))))))]
  (check! (str n " files written and read back by the threads") [] (vec (take 5 wrong))))
(check! "every file holds its own text at the end" []
        (vec (take 5 (filter (fn [i] (not= (text i) (try (slurp (file i)) (catch Throwable e (ex-message e))))) (range n)))))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
