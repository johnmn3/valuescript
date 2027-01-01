;; vs-test-host: native
(ns unit-check-test
  "THE PACK'S UNITS ARE CHECKED ONE BY ONE (src/engine/aot/vs-unit.c unit_check). `vs-unit pack` compiles toolchain/eval-unit.vs
   for its library stream and throws the linked module away, so that compile's own check is off; the two units it then links are
   what the pack ships, and each has to be a module the engine's translator takes. Here one is damaged, four ways, and `pack`'s
   check has to stop on it and name it."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def tool "src/engine/aot/out/vs-unit")
(def good "src/engine/aot/prebuilt/eval-unit/evaluator.wasm")
(defn- check [p]
  (let [r (h/proc-run [tool "check" p] {:in :null :out :capture :err :capture})] [(:exit r) (str (:err r))]))
(defn- run! [argv] (let [r (h/proc-run argv {:in :null :out :capture :err :capture})] (when-not (= 0 (:exit r)) (throw (ex-info (str (:err r)) {:argv argv})))))
(defn- byte-at [p at] (str/trim (:out (h/proc-run ["od" "-An" "-tu1" "-j" (str at) "-N1" p] {:in :null :out :capture}))))
(defn- put-byte! "one byte of the file replaced, given in octal" [p at octal]
  (run! ["sh" "-c" (str "printf '\\" octal "' | dd of=\"$0\" bs=1 seek=" at " conv=notrunc 2>/dev/null") p]))

;; nothing to check is a failure, and says what is missing: an installed pack brings both files
(def missing
  (cond (not (fs/file? tool)) (str "no " tool ": build the engine (cd src/engine/aot && cc -O1 -o out/build build.c && out/build)")
        (not (fs/file? good)) (str "no " good ": the pack brings it, or make it: " tool " pack \"$PWD\" \"$PWD/" (fs/dirname good) "\"")))

(deftest a-bad-unit-is-refused-by-name
  (if missing
    (is (nil? missing) missing)
    (let [_ (run! ["mkdir" "-p" ".work"])   ; in the tree: the test sees the working directory alone, the programs it starts all
          d (fs/temp-dir ".work" "vs-unit-check")
          n (parse-long (first (str/split (str/trim (:out (h/proc-run ["wc" "-c" good] {:in :null :out :capture}))) #"\s+")))
          bad (fn [name damage] (let [p (str d "/" name ".wasm")] (run! ["cp" good p]) (damage p) p))
          refused (fn [p] (let [[rc err] (check p)]
                            (is (= 75 rc) p)
                            (is (str/includes? err (str "the unit " p " is refused: ")) err)
                            (is (re-find #"is refused: \S" err) "and why")))]
      (testing "the unit the pack holds passes" (is (= [0 ""] (check good))))
      (testing "not a module" (refused (bad "header" (fn [p] (put-byte! p 0 "001")))))
      (testing "cut short" (refused (bad "cut" (fn [p] (run! ["sh" "-c" (str "head -c " (quot (* n 2) 3) " \"$1\" > \"$0\"") p good])))))
      (testing "an operand of the wrong type in one function"
        ;; the first `local.get 0, i32.const <one byte>, i32.add` past the middle: its add made the i64 one
        (let [at (parse-long (str/trim (:out (h/proc-run ["sh" "-c" (str "LC_ALL=C grep -obUaP '\\x20\\x00\\x41[\\x00-\\x3f]\\x6a' \"$0\" | cut -d: -f1 | awk '$1 > " (quot n 2) " {print; exit}'") good]
                                                         {:in :null :out :capture}))))]
          (is (some? at))
          (refused (bad "type" (fn [p] (is (= "106" (byte-at p (+ at 4)))) (put-byte! p (+ at 4) "174"))))))
      (fs/rm-rf d))))
