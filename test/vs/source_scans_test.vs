(ns source-scans-test
  "The front's scans of a program's sources (vs.main.java, vs.main.compose, vs.main.read, vs.toolchain.session) read each
   file's own text and ask for a scan's words before they walk it. Their answers are those of the text the compile reads, the
   default core's refer clause in it, walked the long way: the definitions named `long-…` below are the scans as they were
   until 2026-12-27. Asked of every source under `trees`, and of the files build/source-scans-files names, a line each, when
   it is there."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.java :as j]
            [vs.main.read :as rd]
            [vs.toolchain.session :as ses]))

(def root (or (fs/read-text "build/source-scans-root") ""))
(def trees ["/src/java/util" "/src/java/io" "/src/clojure" "/src/vs/main" "/vendor/cohost/resources"])
(def ctx {:vsroot root :pwd "/" :env {} :memo (atom {})})

(defn- sources-under [d]
  (mapcat (fn [[n ty]]
            (let [p (str d "/" n)]
              (cond (= ty 3) (sources-under p)
                    (re-find #"\.(vs|clj|cljc)$" n) [p]
                    :else [])))
          (or (fs/list-entries d) [])))

(def files
  (vec (concat (mapcat (fn [t] (sources-under (str root t))) trees)
               (remove (fn [l] (= l "")) (str/split-lines (or (fs/read-text "build/source-scans-files") ""))))))

(defn- differing "the files for which `was` and `is-now` differ, asked over (own text, the text the compile reads)" [was is-now]
  (vec (take 5 (filter (fn [f] (let [t (or (fs/read-text f) "")] (not= (was f t) (is-now f t)))) files))))

(defn- compiled "the text the compile reads" [f] (or (c/read-source ctx f) ""))

(deftest the-files-are-there
  (is (< 100 (count files)))
  (is (some (fn [f] (str/includes? (compiled f) c/core-surface-marker)) files) "none is on the default core's surface"))

(defn- by-k "a scan's findings, its K rows as whether there is one: java-roots asks no more" [rows]
  [(vec (remove (fn [l] (str/starts-with? l "K ")) rows)) (boolean (some (fn [l] (str/starts-with? l "K ")) rows))])

(deftest java-spellings
  (is (= [] (differing (fn [f _] (by-k (j/java-scan (compiled f)))) (fn [f _] (by-k (j/scan-lines ctx f)))))))

(defn- long-requires [src dl]
  (let [py (rd/requires src dl)]
    ;; the added form lets top-level-requires past its words' check: it reads every form of the text
    [py (rd/distinct-strings (concat py (rd/top-level-requires (str src "\n(require )\n"))
                                     (when (some (fn [l] (str/includes? l "(:require-wit")) (rd/code-lines src)) ["vs.wasm.cabi"])))]))

(deftest requires
  (is (= [] (differing (fn [f _] (long-requires (compiled f) (c/read-dialect ctx f))) (fn [f _] (c/ns-requires ctx f)))))
  (is (= ["a.b" "c"] (rd/top-level-requires "(require 'a.b) \"(require 'x)\" ; (use 'y)\n(clojure.core/use '[c :as d])"))))

(def long-make-re
  #"(new-object|construct\*?|throwable|throw!|:vs-type)[ \t\r\f\v]+\"([A-Za-z_][A-Za-z0-9_.$]*)\"")

(deftest classes-made
  (is (= [] (differing (fn [f _] (vec (for [l (rd/source-lines (compiled f)) m (re-seq long-make-re l)] (nth m 2)))) (fn [_ t] (j/made-classes t)))))
  (is (= ["a.B" "C"] (j/made-classes "(j/construct* \"a.B\") (x :vs-type\t\"C\")"))))

(defn- long-spelled [pre post nms t]
  (let [ls (rd/code-lines t)]
    (vec (filter (fn [n] (let [re (re-pattern (str pre (str/replace n "." "\\.") post))] (some (fn [l] (re-find re l)) ls))) nms))))

(deftest aliases-and-default-modules
  (let [nms ["React" "ReactDOM" "console" "JSON" "document"]]
    (is (= [] (differing (fn [f _] (long-spelled "(^|[^A-Za-z0-9_.$/-])js/" "([^A-Za-z0-9_.$-]|$)" nms (compiled f)))
                         (fn [_ t] (c/js-names-in nms t)))))
    (is (= ["React"] (c/js-names-in nms "(js/React x) \"js/console\" ; js/JSON\n(xjs/document)"))))
  (is (= [] (differing (fn [f _] (long-spelled "(^|[^A-Za-z0-9_.$/-])" "/[A-Za-z0-9_*+!?<>=-]" c/default-modules (compiled f)))
                       (fn [_ t] (c/modules-in t)))))
  (is (= ["vs.atom"] (c/modules-in "(vs.atom/open p) \"vs.region/map\""))))

(deftest macros-defined
  (is (= [] (differing (fn [f _] (boolean (some (fn [l] (re-find #"(^|[^\"])\(defmacro([ \t\n\r\f\v]|$)" l)) (rd/source-lines (compiled f)))))
                       (fn [_ t] (rd/defmacro-line? t)))))
  (is (= [true true false false] (mapv rd/defmacro-line? ["(defmacro a [])" "x\n (defmacro" "\"(defmacro a\"" "(defmacros)"]))))

(defn- long-ns-name [nsf]
  (when nsf
    (let [s (str/trim (.slice (str/trim nsf) 3))
          n (.-length s)
          e (loop [i 0] (if (and (< i n) (not (contains? #{32 9 10 13 12 41} (.charCodeAt s i)))) (recur (inc i)) i))]
      (when (pos? e) (.slice s 0 e)))))

(deftest a-namespace-forms-name
  (is (= [] (differing (fn [f _] (long-ns-name (first (rd/ns-form-src (compiled f))))) (fn [f _] (rd/form-ns-name (first (rd/ns-form-src (compiled f))))))))
  (doseq [t [nil "(ns)" "(ns a)" " \n(ns\n  a.b\n (:require c))" "(ns a.b(:use c))" "(ns ^{:x 1} a)"]]
    (is (= (long-ns-name t) (rd/form-ns-name t)) (pr-str t))))

(defn- long-path [p]
  (str "/" (str/join "/" (reduce (fn [acc x] (cond (or (= x "") (= x ".")) acc (= x "..") (if (seq acc) (pop acc) acc) :else (conj acc x)))
                                 [] (str/split p #"/")))))

(deftest paths
  (doseq [p ["/" "//" "/a" "/a/" "/a/b.c" "/a//b" "/a/./b" "/a/../b" "/a/.." "/a/." "/.a/b" "/a/.b" "/a/..b" "/a/b.." "/a./b" "/../a" "a/b" "a" "" "/a/b/../../.."]]
    (is (= (long-path p) (fs/normalize p)) p)))

(defn- long-space? [c] (or (<= 9 c 13) (= c 32) (<= 28 c 31) (= c 133) (= c 160)))
(defn- long-alnum? [c]
  (cond (< c 128) (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122))
        (< c 192) (or (= c 170) (= c 178) (= c 179) (= c 181) (= c 185) (= c 186) (<= 188 c 190))
        :else (and (not= c 215) (not= c 247))))
(defn- long-forms [t]
  (let [n (.-length t) sub (fn [s e] (.slice t s (min e n)))]
    (loop [i 0 depth 0 start -1 out []]
      (if (>= i n)
        (if (>= start 0) (conj out (.slice t start n)) out)
        (let [c (.charCodeAt t i) at (if (< start 0) i start)]
          (cond
            (= c 59) (recur (loop [k i] (if (and (< k n) (not= 10 (.charCodeAt t k))) (recur (inc k)) k)) depth start out)
            (or (= c 34) (= c 92))
            (let [e (if (= c 34)
                      (loop [k (inc i)] (cond (>= k n) (inc (max k n)) (= 92 (.charCodeAt t k)) (recur (+ k 2)) (= 34 (.charCodeAt t k)) (inc k) :else (recur (inc k))))
                      (loop [k (+ i 2)] (if (and (< k n) (long-alnum? (.charCodeAt t k))) (recur (inc k)) k)))]
              (if (= depth 0) (recur e depth -1 (conj out (sub at e))) (recur e depth at out)))
            (contains? #{40 91 123} c) (recur (inc i) (inc depth) at out)
            (contains? #{41 93 125} c) (if (and (= depth 1) (>= start 0)) (recur (inc i) 0 -1 (conj out (sub start (inc i)))) (recur (inc i) (dec depth) start out))
            (or (long-space? c) (= c 44)) (if (and (= depth 0) (>= start 0)) (recur (inc i) depth -1 (conj out (sub start i))) (recur (inc i) depth start out))
            :else (recur (inc i) depth at out)))))))

(deftest forms
  (is (= [] (differing (fn [f _] (long-forms (compiled f))) (fn [f _] (vec (ses/split-forms (compiled f)))))))
  (doseq [t ["" "a" "a b" "a-1/x (b c)" "(a) b;c\nd" "\"x\" y" "\"x" "\\a b" "\\newline" "^x (y)" "'a" ")" "(a" "a,b" "#{a} [b] {c d}" "a\"b\"c" "Z a"]]
    (is (= (long-forms t) (vec (ses/split-forms t))) (pr-str t))))

;; ── what the factory answers ──────────────────────────────────────────────────────────────────────────────────────────

(def tree "/tmp/vs-source-scans-test")

(deftest the-factorys-answers
  (let [put (fn [nm t] (let [p (str tree "/src/java/" nm)] (fs/mkdirs (fs/dirname p)) (fs/write-file p t) p))
        a (put "util/A.vs" "(ns java.util.A (:require [b.c :as c]))\n(j/construct* \"x.Y\")\n(register-class! \"java.util.A\" {:ctor f \"size\" (fn [_] 1)})\n(.foo x)\n")
        b (put "B.vs" "(def x 1)\n")
        to (str tree "/scans")
        of (fn [m] (merge {:vsroot tree :pwd "/" :env {} :memo (atom {}) :scans to} m))
        ask (fn [ctx p] [(j/scan-lines ctx p) (c/ns-requires ctx p) (vec (j/java-classes ctx [p])) (vec (j/java-regs ctx ["size" "foo"] [p]))])
        none (of {:scans (str tree "/absent")})
        kept (fn [ctx p k] (c/own-lines ctx k p (fn [] ["scanned"])))]
    (is (= 2 (j/write-factory-scans! (of {:env {"VS_LINK_CORE" "1"}}) to)))
    (testing "are a scan's own" (doseq [p [a b]] (is (= (ask none p) (ask (of {}) p)) p)))
    (testing "are read, not made again"
      (is (= ["x.Y"] (kept (of {}) a "lits-v1")))
      (is (= [] (kept (of {}) b "lits-v1"))))
    (testing "do not stand for an edited source, a new kind of scan or a file outside the tree"
      (put "util/A.vs" "(ns java.util.A)\n(j/construct* \"x.Z\")\n")
      (is (= ["scanned"] (kept (of {}) a "lits-v1")))
      (is (= ["scanned"] (kept (of {}) b "lits-v2")))
      (is (= ["scanned"] (kept (of {:vsroot (str tree "/src")}) b "lits-v1"))))))
