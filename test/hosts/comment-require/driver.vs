(ns comment-require.driver
  "A require Clojure never evaluates orders no file (src/vs/main/read.vs top-level-requires).
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/comment-require/driver.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   lib/rich/low.vs requires rich.top and rich.sum in a (comment …) at its end; both require rich.base, which requires rich.low.
   A launch compiles file by file, each after those it requires. MEASURED before (2026-12-31, main's source too): the comment was
   read as a require, so both were compiled before rich.base, whose macros they call, and a macro's call was compiled as a
   function's: (twice 7) ended the program, `Wrong number of args (1) passed to a fn`, and (add-up 1 2 3 4), a macro of any number of
   arguments, gave (clojure.core/+ 3 4) with exit 0. The JVM prints the lines below. The library is a copy of its own, so
   no earlier run has compiled it."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def home (str pwd "/test/hosts/comment-require"))
(def dir (str pwd "/build/comment-require-" (System/currentTimeMillis)))
(defn put! [f t] (fs/mkdirs (fs/dirname f)) (when-not (fs/write-file f t) (throw (ex-info (str "not written: " f) {}))))

(def bad (atom 0))
(doseq [f ["low" "base" "top" "sum"]] (put! (str dir "/lib/rich/" f ".vs") (fs/read-text (str home "/lib/rich/" f ".vs"))))
(doseq [[n text want] [["p" "(ns p (:require [rich.base :as b] [rich.top :as t]))\n(println (b/g 1) (t/all))\n" "[:h 1] [[7 7] [:h 5]]"]
                       ["q" "(ns q (:require [rich.base :as b] [rich.sum :as s]))\n(println (b/g 1) (s/ten))\n" "[:h 1] [10 [:h 5]]"]]]
  (put! (str dir "/" n "/" n ".vs") text)
  (let [r (h/proc-wait (h/proc-spawn [(str pwd "/bin/vs") "run" (str dir "/" n "/" n ".vs")]
                                     {:in :null :out :capture :err :capture :env {"VS_LIB_ROOTS" (str dir "/lib")}}))
        ok? (and (= 0 (:exit r)) (= want (str/trim (:out r))))]
    (when-not ok? (swap! bad inc))
    (println (str (if ok? "ok   " "FAIL ") n " answers as on the JVM" (if ok? "" (str ": exit " (:exit r) " " (:out r) (:err r)))))))
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
