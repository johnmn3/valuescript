(ns run-edit.driver
  "`vs run` of an edited file answers what a first run of the same text answers.
   Run: bin/vs run test/hosts/run-edit/driver.vs [p1.vs p2.vs …]

   A second launch of a file reuses the records of its unchanged definitions (src/vs/main/run.vs, THE INCREMENTAL RUN).
   One file is written with the text of p1.vs and run, then with p2.vs and run, then p3.vs: after each edit its lines are
   compared with those of a file that never held another text. p2.vs changes what each caller depends on and leaves the
   caller as it was: 23 changes of a callee, then a second definition, a redefinition by with-redefs, with-redefs-fn,
   alter-var-root, intern, a def from another namespace, a set!, a def inside a `when`. p3.vs takes those out again.

   MEASURED before (2026-12-25): after the edit to p2.vs a caller of a twice-defined name answered the first
   definition's value, and a caller under a new with-redefs the unredefined one's; a first run of p2.vs was right.
   A launch whose records are refused links the whole program instead and answers right, so a refusal is a failure of its own
   here: MEASURED before (2026-12-30), p3.vs was refused, `RECORDS-LOST p.vs p/zhcap_c_reduce`, under a RESULT: PASS.
   It is a program and not a deftest because `vs test` runs a test with no host that starts processes."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def home "test/hosts/run-edit")
(def pwd (System/getenv "PWD"))
;; relative on purpose: `vs run` gives a program the working directory as its root, so an absolute path is written under it
(def dir (str "build/run-edit-" (System/currentTimeMillis)))

;; the launches whose records were not written
(def refused (atom []))

(defn run-text!
  "<dir>/<sub>/p.vs written with the text of <home>/<src> and run -> its printed lines"
  [sub src]
  (let [d (str dir "/" sub) f (str d "/p.vs") t0 (System/currentTimeMillis)]
    ;; a run that ran nothing proves nothing: two launches that fail alike print equal (empty) output, so each step is checked
    (when-not (fs/mkdirs d) (throw (ex-info (str "no directory " d) {})))
    (when-not (fs/write-file f (fs/read-text (str home "/" src))) (throw (ex-info (str "not written: " f) {})))
    (let [r (h/proc-run [(str pwd "/bin/vs") "run" f] {:in :null :out :capture :err :capture})]
      (println (str "ran " src " in " sub "/ · exit " (:exit r) " · " (quot (- (System/currentTimeMillis) t0) 1000) " s"))
      (when (not= 0 (:exit r)) (throw (ex-info (str src " did not run: exit " (:exit r) " " (:err r)) {})))
      (doseq [l (str/split-lines (:err r))]
        (when (str/includes? l "RECORDS-LOST") (swap! refused conj (str src " in " sub "/: " l))))
      (str/split-lines (:out r)))))

;; each program prints one line a case
(def min-lines 20)
(defn compare! [src edited fresh]
  (let [n (max (count edited) (count fresh))
        bad (filter (fn [i] (not= (get edited i) (get fresh i))) (range n))]
    (doseq [i bad] (println (str "FAIL " src ": after the edit `" (get edited i) "`, a first run `" (get fresh i) "`")))
    (println (str src ": " (- n (count bad)) " of " n " lines equal"))
    (if (< n min-lines) (do (println (str "FAIL " src ": " n " lines, at least " min-lines " expected")) (inc (count bad))) (count bad))))

;; the run records of these files stay in the cache (<cache>/vs/run-records/<key>/…run-edit-<time>…): a program cannot reach it
(defn clean! [] (fs/rm-rf dir))

(let [srcs (or (seq *command-line-args*) ["p1.vs" "p2.vs" "p3.vs"])
      _ (run-text! "edited" (first srcs))
      bad (reduce (fn [bad src]
                    (let [e (run-text! "edited" src)] (+ bad (compare! src e (run-text! (str "fresh-" (fs/stem src)) src)))))
                  0 (rest srcs))
      _ (doseq [l @refused] (println (str "FAIL " l)))
      bad (+ bad (count @refused))]
  (if (= "1" (System/getenv "RUN_EDIT_KEEP")) (println "kept:" dir) (clean!))
  (println (str "RESULT: " (if (= bad 0) "PASS" (str "FAIL (" bad " lines)"))))
  (System/exit (if (= bad 0) 0 1)))
