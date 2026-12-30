(ns closure-names.driver
  "A closure is named by its content (src/vs/jit_wasm.vs -u37-hash-flat-node): one text, one name, whatever was compiled
   before it.
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/closure-names/driver.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   k/a.clj and k/b.clj each make the same function, one that has a name of its own. One program requires a then b, the other
   b then a. MEASURED before (2026-12-27): three such functions of one session, three names for one module; the name took in a
   number that counts the named functions the session had analyzed. A record compiled after an edit then differed from the
   first launch's of the same text.
   o and i of k/c.clj differ in one thing: which of two nested functions the inner one calls. They are two names.

   KNOWN RED (2026-12-29): `the same function in two files is one closure` answers 2, not 1: the number is still in the name.
   -u37-hash-flat-node writes a named function's selfSlot, and each mention of it (IRLocal slot), as the session's own count. A change
   of program_runtime.vs cidh does not reach it: the link leaves that function out of the core (its body there is `unreachable`), tried
   2026-12-29, the same two names to the digit.
   The answers are right. What it costs is a second record of one function and a compile after an edit above it; the case that
   would answer wrong, one name for two functions, is mixing.vs's and passes. docs/receipts/2026-12-28-private-names/README.md."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/closure-names-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn check! [what want got]
  (println (str (if (= got want) "ok   " "FAIL ") what (if (= got want) "" (str ": " (pr-str got) ", not " (pr-str want)))))
  (when-not (= got want) (swap! bad inc)))
(defn run! [f] (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/" f)] {:in :null :out :capture :err :capture}))
(defn closures
  "the closures among the records kept of the program's file f"
  [f]
  (let [at (str (or (System/getenv "XDG_CACHE_HOME") (str (System/getenv "HOME") "/.cache")) "/vs/run-records")
        ls (fn [d] (str/split-lines (or (:out (h/proc-run ["find" d "-path" (str "*" (str/replace (str dir "/" f) "/" "%") "/records/*") "-name" "clo-*"]
                                                          {:in :null :out :capture :err :null})) "")))]
    (set (keep (fn [p] (second (re-find #"(clo-[0-9a-f]+)[^/]*$" p))) (ls at)))))

(defn same [n] (str "(ns k." n ")\n(defn " n "0 [x] (inc x))\n(defn mk [g] (fn down [x] (if (pos? x) (down (g x)) [:end x])))\n"))
(put! "k/a.clj" (same "a"))
(put! "k/b.clj" (same "b"))
(put! "k/c.clj" (str "(ns k.c)\n(defn o [] (fn a [k] (if (= k 0) :outer (fn b [j] (if (= j 0) :inner (a 0))))))\n"
                     "(defn i [] (fn a [k] (if (= k 0) :outer (fn b [j] (if (= j 0) :inner (b 0))))))\n"))
(put! "ab.vs" "(ns ab (:require [k.a :as a] [k.b :as b]))\n(println ((a/mk dec) 3) ((b/mk dec) 2))\n")
(put! "ba.vs" "(ns ba (:require [k.b :as b] [k.a :as a]))\n(println ((a/mk dec) 3) ((b/mk dec) 2))\n")
(put! "c.vs" "(ns c (:require [k.c :as c]))\n(println (((c/o) 1) 1) (((c/i) 1) 1))\n")
(doseq [f ["ab.vs" "ba.vs"]] (check! (str f " answers") "[:end 0] [:end 0]" (str/trim (:out (run! f)))))
(check! "the same function in two files is one closure" 1 (count (closures "ab.vs")))
(check! "whichever file comes first" (closures "ab.vs") (closures "ba.vs"))
(check! "which function the inner one calls" ":outer :inner" (str/trim (:out (run! "c.vs"))))
(check! "two outer functions and two inner ones" 4 (count (closures "c.vs")))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
