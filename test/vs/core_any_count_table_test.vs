(ns core-any-count-table-test
  "Every core function that takes any number of arguments can be called with many, or stands below with its reason.

   A core fn used as a value past three arguments, and in a program with a macro any call of one past eight, goes through
   `apply`'s own tables of names (core.vs, the functions in `tables`), and a name in none of them through the link: its
   any-count row (`prog--<name>--&`), else \"Wrong number of args\" ($calln and $lk_pkarm, since 2026-12-26). The value of a
   core fn that code LOADED into a running image reads (a REPL's) has the tables only.
   `apply`, `every-pred`, `some-fn` and `vary-meta` were in none until 2026-12-25, and no program loading vs.flat compiled.
   Read from the source: what core.vs declares (`;;@arity name n+`) against the names its tables test. The calls
   themselves are session_wide_core_call_test.vs's and core_any_count_as_values_test.vs's."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(def source (slurp "src/vs/core.vs"))

(def tables
  ["prog-h-hof-applycoll" "prog-h-hof-bitname?" "prog-h-hof-numname?" "prog-h-hof-foldname?" "prog-h-hof-applyrest"
   "prog-h-hof-applyall" "prog-h-hof-numcmp?" "prog-h-hof-spreadkind" "prog-h-hof-spreadkind2"])

(def by-its-row
  "the names no table has whose any-count row the link finds"
  ["*'" "+'" "-'" "agent" "aget" "alter" "aset" "aset-boolean" "aset-byte" "aset-char" "aset-double" "aset-float"
   "aset-int" "aset-long" "aset-short" "atom" "await" "await-for" "clojure.set/difference"
   "clojure.set/intersection" "clojure.set/union" "commute" "create-struct" "eduction" "extend"
   "make-array" "pcalls" "printf" "ref" "restart-agent" "send" "send-off" "send-via" "sequence"
   "sorted-map-by" "sorted-set-by" "struct" "struct-map" "vs.core/num-addx" "vs.core/num-mulx"
   "vs.core/num-subx"])

(def not-served
  "name -> why no table has it. An entry whose name a table serves, or core.vs no longer declares, is stale: remove it"
  (merge
   (zipmap by-its-row (repeat "served by its any-count row in a program; open in code loaded into a running image"))
   (zipmap ["bound?" "bytes" "construct-proxy" "get-proxy-class" "iteration" "load" "not-any?" "not-every?"
            "pmap" "refer" "require" "slurp" "spit" "thread-bound?" "use" "with-bindings*"]
           (repeat "open: core.vs has no any-count row for it"))))

(defn any-count "the names core.vs declares with an open count, `name 2+`" []
  (->> (str/split-lines source)
       (filter (fn [l] (str/starts-with? l ";;@arity ")))
       (mapcat (fn [l] (partition 2 (str/split (str/trim (subs l 9)) #"\s+"))))
       (filter (fn [[_ n]] (str/ends-with? n "+")))
       (map first)
       set))

(defn body "the text of core.vs's function d, up to the next definition" [d]
  (let [i (str/index-of source (str "\n(defn " d " "))]
    (when i (subs source i (or (str/index-of source "\n(def" (+ i 1)) (count source))))))

(defn named "the names function d tests its argument against, `(= nm \"…\")`" [d]
  (map second (re-seq #"\(= nm \"([^\"]+)\"\)" (or (body d) ""))))

(deftest the-tables-are-read
  (is (= [] (vec (filter (fn [d] (empty? (named d))) tables))) "a table that is gone, or no longer written this way")
  (is (< 100 (count (any-count)))))

(deftest every-any-count-function-is-served-or-listed
  (let [served (set (mapcat named tables)) declared (any-count)]
    (is (= [] (vec (sort (remove (fn [n] (or (served n) (not-served n))) declared))))
        "takes any number of arguments, and is neither in a table nor listed with a reason")
    (is (= [] (vec (sort (filter (fn [n] (or (served n) (not (declared n)))) (keys not-served)))))
        "listed as not served, and served or no longer declared")))

(deftest the-names-served-by-a-row-have-one
  (is (= [] (vec (remove (fn [n] (str/includes? source (str "\n(defn prog--" (str/replace (str/replace n "." "-") "/" "--") "--& [")))
                         by-its-row)))))
