(ns toolchain-manifest-test
  "vs.toolchain.manifest's member source digests — vs/toolchain/manifest.vs `members` and `digests`, by which
   check-artifact-freshness measures a landing's kept members: top-forms normalizes a source's top-level lists as
   member-src.py's top_forms does, undoc sets a defn / defn- / defmacro docstring aside as its --code does, name-lines
   reads a names file as it reads its stdin, and source-digests answers its lines over a corpus tree. The expected
   values were computed independently by vs/scripts/the-link/member-src.py over the same text. The tree is the
   committed fixture vs/toolchain/fixtures/linktools/repo-tree, read relative to the working directory: the suite runs
   from the repository root, and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.manifest :as man]
            [vs.toolchain.sha256 :as sha256]))

(defn- forms
  "the normalized text of every top-level list of src"
  [src]
  (let [[text bounds nf] (man/top-forms src)]
    (mapv (fn [k] (subs text (aget bounds (* 2 k)) (aget bounds (inc (* 2 k))))) (range nf))))

(defn- digest [t] (subs (sha256/hex t) 0 16))

(deftest normalized-forms
  (testing "comments dropped, whitespace and commas collapsed outside strings; a top-level string skipped, and a top-level vector's brackets (a list inside one is a form)"
    (let [fs (forms "\"top string (def no 1)\"\n[skipped (def no 2)]\n(def   a\n\t,  1) ; tail\n(defn f\n  \"doc\"\n  [x]\n  ;; a comment\n  (str \"a  b\" \\space x))\n")]
      (is (= ["(def no 2)" "(def a 1)" "(defn f \"doc\" [x] (str \"a  b\" \\space x))"] fs))
      (is (= ["1d228f2a19dad9a7" "7839afe24eabe69b" "ebfc64d706e31cc8"] (mapv digest fs)))
      (is (= "d0d7ff86302f9bbf" (digest (man/undoc (nth fs 2)))) "the --code digest: the docstring set aside")))
  (testing "a character literal is never an opening bracket: the space after `\\(`, `\\[` and `\\{` stays"
    (is (= ["(ns t)" "(def lit [\\( \"s\" \\[ :k])" "(defn f \"doc\" [c] (case c \\( 1 \\{ x))"]
           (forms "(ns t) ; c\n(def lit [\\( \"s\" \\[\n  :k])\n(defn f \"doc\" [c] (case c \\( 1 \\{ x))\n")))))

(deftest docstring-aside
  (testing "a defn / defn- / defmacro docstring: the string right after the name, a space after it"
    (is (= "(defn f [x] x)" (man/undoc "(defn f \"doc\" [x] x)")))
    (is (= "(defn- g [] 1)" (man/undoc "(defn- g \"a \\\"q\\\" b\" [] 1)")))
    (is (= "(defmacro m [] 1)" (man/undoc "(defmacro m \"d\\\\\" [] 1)")))
    (is (= "(defn e [] 0)" (man/undoc "(defn e \"\" [] 0)"))))
  (testing "any other form as it is"
    (is (= "(defn ^:private p \"doc\" [] 1)" (man/undoc "(defn ^:private p \"doc\" [] 1)")))
    (is (= "(defn k \"doc\"[x] x)" (man/undoc "(defn k \"doc\"[x] x)")))
    (is (= "(defn h \"only\")" (man/undoc "(defn h \"only\")")))
    (is (= "(def v \"not a defn docstring\" 1)" (man/undoc "(def v \"not a defn docstring\" 1)")))))

(deftest names-file
  (is (= ["a/b" "c/d" "e/f"] (man/name-lines "  a/b  \n\n\tc/d\r\ne/f"))))

(def ^:private tree
  (if (try (slurp "vs/toolchain/fixtures/linktools/repo-tree/vs/src/vs/reader.vs") true (catch Exception e false))
    "vs/toolchain/fixtures/linktools/repo-tree"
    "toolchain/fixtures/linktools/repo-tree"))

(deftest digests-over-a-tree
  (testing "a digest; absent when no form defines the name; no-file for a namespace no corpus file has"
    (is (= (str "vs.reader/smoke-reader 118568697cf4b27c vs/src/vs/reader.vs\n"
                "vs.reader/no-such-member absent vs/src/vs/reader.vs\n"
                "vs.reader absent vs/src/vs/reader.vs\n"
                "vs.nope/x no-file -\n")
           (man/source-digests tree ["vs.reader/smoke-reader" "vs.reader/no-such-member" "vs.reader" "vs.nope/x"] false))))
  (testing "no-file, with the file, for a tree that lacks it"
    (is (= "vs.reader/smoke-reader no-file vs/src/vs/reader.vs\n"
           (man/source-digests (str tree "/no-such-dir") ["vs.reader/smoke-reader"] true)))))
