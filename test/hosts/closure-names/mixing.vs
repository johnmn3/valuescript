(ns closure-names.mixing
  "Closures compiled by different sessions and run in one program: each keeps its own body, though a closure that holds a
   function with a name of its own is not always named alike (src/vs/kernel/wasm/program_runtime.vs cidh; driver.vs beside
   this file has that gap).
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/closure-names/mixing.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   k/a.clj and k/b.clj: a function that names itself, with a function inside that calls it. The inner text is the same in
   both files and the outer one is not, so an inner closure named without its holder would run with the other file's."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/closure-mixing-" (System/currentTimeMillis)))
(def bad (atom 0))
(defn put! [f t] (fs/mkdirs (fs/dirname (str dir "/" f))) (when-not (fs/write-file (str dir "/" f) t) (throw (ex-info (str "not written: " f) {}))))
(defn check!
  "the program over the libraries ns answers want, and its launch says of no record that it was lost or refused"
  [what ns want]
  (put! "m.vs" (str "(ns m (:require " (str/join " " (map (fn [n] (str "[k." n " :as " n "]")) ns)) "))\n(println "
                    (str/join " " (map (fn [n] (str "(" n "/go 3)")) ns)) ")\n"))
  (let [r (h/proc-run [(str pwd "/bin/vs") "run" (str dir "/m.vs")] {:in :null :out :capture :err :capture})
        got (str/trim (:out r))
        lost (filter (fn [l] (re-find #"(?i)lost|not written|refused|whole again" l)) (str/split-lines (or (:err r) "")))
        ok? (and (= got want) (= 0 (:exit r)) (empty? lost))]
    (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " got ", not " want " (exit " (:exit r) ") " (if (= got want) (str/join " | " lost) (:err r))))))
    (when-not ok? (swap! bad inc))))

(defn lib [n more]
  (str "(ns k." n ")\n" more
       "(defn nest [] (fn me [n] (if (= n 0) :" n "1 (first (mapv (fn [y] (me (dec y))) [n])))))\n"
       "(defn mk [g] (fn down [x] (if (pos? x) (down (g x)) [:end x])))\n"
       "(defn go [n] [((nest) n) ((mk dec) n)])\n"))
(def above "(defn z [g] (fn zz [x] (if (pos? x) (zz (g x)) x)))\n")
(put! "k/a.clj" (lib "a" ""))
(put! "k/b.clj" (lib "b" ""))
(check! "a" ["a"] "[:a1 [:end 0]]")
(check! "b in its place" ["b"] "[:b1 [:end 0]]")
(check! "both" ["a" "b"] "[:a1 [:end 0]] [:b1 [:end 0]]")
(check! "the other way round" ["b" "a"] "[:b1 [:end 0]] [:a1 [:end 0]]")
(put! "k/a.clj" (lib "a" above))
(check! "a function that names itself put in above" ["b" "a"] "[:b1 [:end 0]] [:a1 [:end 0]]")
(put! "k/a.clj" (lib "a" ""))
(check! "and taken out" ["b" "a"] "[:b1 [:end 0]] [:a1 [:end 0]]")
;; down is one text in both files: one of them loses it, the other must keep it
(put! "k/a.clj" "(ns k.a)\n(defn go [n] :gone)\n")
(check! "one file loses the function both have" ["a" "b"] ":gone [:b1 [:end 0]]")
(put! "k/a.clj" (str/replace (lib "a" "") "[:end x]" "[:fin x]"))
(check! "one file changes it" ["a" "b"] "[:a1 [:fin 0]] [:b1 [:end 0]]")
(fs/rm-rf dir)
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
