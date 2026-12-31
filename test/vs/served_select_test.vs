(ns served-select-test
  "A program's stream of VS's own sources is selected from the whole stream (vs.toolchain.served/select, THE INDEX), not made
   from their records on the user's machine. Over six sources of the served closure and their committed records: what is
   selected is what `records` makes for the same sources, file by file, but for the numbers of the forms, which stay the
   whole stream's. InvalidPathException names lifted closures only URISyntaxException carries, so a selection of it alone
   links those ahead."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]
            [vs.toolchain.records :as r]
            [vs.toolchain.served :as served]))

(def dir "build/served-select-test")
(def tree (str dir "/tree"))
(def sources
  ["src/java/net/URISyntaxException.vs" "src/java/nio/file/InvalidPathException.vs" "src/java/util/DuplicateFormatFlagsException.vs"
   "src/java/util/FormatFlagsConversionMismatchException.vs" "src/java/util/IllegalFormatConversionException.vs"
   "src/java/util/UnknownFormatConversionException.vs"])

(defn- copy-dir! [from to]
  (fs/mkdirs to)
  (doseq [n (fs/list-names from)] (fs/copy-file (str from "/" n) (str to "/" n))))

(defn- tree-of! "a tree at t whose served closure is the sources srcs, with their records" [t srcs]
  (fs/mkdirs (str t "/toolchain"))
  (fs/write-file (str t "/toolchain/eve-closure.txt") (str (str/join "\n" srcs) "\n"))
  (fs/write-file (str t "/toolchain/cohost-closure.txt") "")
  (doseq [s srcs]
    (fs/mkdirs (fs/dirname (str t "/" s)))
    (fs/copy-file s (str t "/" s)))
  (let [mine (set srcs)
        nss (cons "_" (mapcat (fn [s] (let [n (-> s (subs 4 (- (count s) 3)) (str/replace "/" "."))] [(r/esc n) (r/esc (str (char 1) "va" n))])) srcs))]
    (doseq [ns nss d (or (fs/list-names (str "records/" ns)) [])]
      (let [f (str "records/" ns "/" d) x (fs/read-text (str f "/record"))]
        (when (and x (contains? mine (second (re-find #"\nsource ([^\n]+)\n" x)))) (copy-dir! f (str t "/records/" ns "/" d)))))))

(defn- tree! "the tree of the six sources" []
  (fs/rm-rf dir)
  (tree-of! tree sources))

(defn- lines [d n] (str/split-lines (fs/read-text (str d "/" n))))

(defn- entries "a bundle's definitions in their order, each as if it were numbered 0" [d]
  (let [s (r/read-bytes (str d "/eve.vsrb")) {:keys [at end]} (#'served/bundle-places s) starts (map second (sort-by first at))]
    (mapv (fn [a z] (#'served/renumber (.slice s a z) 0)) starts (concat (rest starts) [end]))))

(defn- rows [d] (let [[recs clos] (r/parse-prec (r/read-bytes (str d "/p.rec")))] [(mapv (fn [x] (dissoc x :form)) recs) clos (mapv :form recs)]))

(defn- made-and-selected [wants k]
  (let [made (str dir "/made" k) sel (str dir "/sel" k) full (str dir "/full")
        srcs (str/split-lines (with-out-str (served/java-closure tree (str tree "/records") tree wants)))]
    (fs/mkdirs made) (fs/mkdirs sel)
    (with-out-str (served/records tree (str tree "/records") made made tree srcs))
    (let [got (atom nil)]
      (with-out-str (reset! got (served/select full sel wants)))
      (served/stage-modules! sel sel)
      {:made made :sel sel :srcs srcs :got @got})))

(deftest a-selection-is-what-the-records-make
  (tree!)
  (fs/mkdirs (str dir "/full"))
  (with-out-str (served/records tree (str tree "/records") (str dir "/full") (str dir "/full") tree nil))
  (doseq [[k wants ahead?] [[1 ["src/java/nio/file/InvalidPathException.vs"] true]
                            [2 ["src/java/util/UnknownFormatConversionException.vs" "src/java/net/URISyntaxException.vs"] true]
                            [3 sources false]]]
    (let [{:keys [made sel srcs got]} (made-and-selected wants k)
          [mrows mclos mforms] (rows made) [srows sclos sforms] (rows sel)]
      (testing (str wants)
        (is (= srcs got) "the sources reached")
        (doseq [n ["run" "names" "macros" "namespaces" "files.sha256" "shapes.vs" "shapes.forms"]] (is (= (lines made n) (lines sel n)) n))
        (is (= mrows srows) "the link's rows")
        (is (= mclos sclos) "the closures' rows")
        (is (= (entries made) (entries sel)) "what a session installs")
        (is (= (r/bundle-deps (r/read-bytes (str sel "/eve.vsrb"))) (r/read-bytes (str sel "/eve.vsrb.deps"))) "what its definitions name")
        (is (= (map (fn [i] (r/read-bytes (str made "/m" i ".wasm"))) (range (count mrows)))
               (map (fn [i] (r/read-bytes (str sel "/m" i ".wasm"))) (range (count srows)))) "the modules")
        (is (= (count (partition-by identity mforms)) (count (partition-by identity sforms))) "a form's rows stand together")
        (is (apply <= sforms) "in rising order")
        (is (< (peek sforms) (parse-long (first (lines sel "forms")))) "a program's forms are numbered after them")
        (is (= ahead? (zero? (first sforms))) "what another source carries is numbered from 0, below every source's")))))

(deftest a-source-outside-the-closure-is-refused
  (is (= "java-closure: src/none.vs is outside the closure"
         (try (served/select (str dir "/full") (str dir "/none") ["src/none.vs"]) (catch :default e (ex-message e))))))

;; (UUID/randomUUID) constructs a java.util.Random, and UUID.vs neither requires nor calls that source: the class is named
;; in a string, which vs.interop/construct looks up at run time. MEASURED before: java-closure answered UUID.vs without
;; Random.vs, and a program served eve.fast-proto the same way stopped at its start, "No matching ctor found for class
;; java.util.concurrent.ConcurrentHashMap taking 0 args"
(deftest a-source-reaches-the-class-it-constructs
  (let [t (str dir "/classes") uuid "src/java/util/UUID.vs" random "src/java/util/Random.vs"]
    (fs/rm-rf t)
    (tree-of! t [random uuid])
    (is (= [random uuid] (str/split-lines (with-out-str (served/java-closure t (str t "/records") t [uuid])))))
    (is (= [random] (str/split-lines (with-out-str (served/java-closure t (str t "/records") t [random])))))))
