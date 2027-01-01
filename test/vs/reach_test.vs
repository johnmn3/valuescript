(ns reach-test
  "What a session that loads a file is given of the files before it (vs.main.plan reach, lacking): the definitions the file
   names, said and not run; a macro it names, run with all its code reaches and with the statements that fill what it reads;
   everything, where a macro looks names up as it runs. And what is asked for again when a compile's code names a definition
   it was not told of."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.plan :as plan]
            [vs.toolchain.records :as records]))

(defn d
  "a definition's lines in a file's kept part: kind+flags, its name, the entry it stands under, what it was built against, what
   its code names, the classes it may name"
  ([flags nm] (d flags nm nm [] [] []))
  ([flags nm deps code] (d flags nm nm deps code []))
  ([flags nm entry deps code classes]
   (str "N\t" flags "\tdig\tsha\t" entry "\t" nm "\n"
        (str/join (map (fn [x] (str "D " x "\n")) deps))
        (when (seq code) (str "L " (str/join "\t" code) "\n"))
        (when (seq classes) (str "C " (str/join "\t" classes) "\n")))))

(def part-a
  (str "\n"
       (d "f" "a/plain" [] ["a/helper"])
       (d "f" "a/helper")
       (d "fv" "a/rest-fn")
       (d "vrh" "a/table")
       (d "f" "a/put!" ["cohost.core/swap!"] ["a/table" "cohost.core/swap!"])
       (d "-rh" "a/__form5" [] ["a/put!"])
       (d "-rh" "a/__form6" [] ["a/helper"])
       (d "f" "a/lookup" [] ["a/table" "clo-1"])
       (d "fm" "a/mac" ["a/other-mac"] ["a/lookup"])
       (d "fm" "a/other-mac" [] ["resolve"])
       (d "fm" "a/asks" [] ["a/asker"])
       (d "f" "a/asker" [] ["resolve"])
       (d "-rh" "a/__form9" "a/plain" [] ["a/plain"] [])
       (d "-rhs" "k.Box/__form0" "k.Box/__form0" [] ["vs.interop/register-class!"] ["k.Box" "k.Lid"])
       (d "-rhs" "k.Lid/__form0" "k.Lid/__form0" [] ["vs.interop/register-class!"] ["k.Lid"])
       (d "f" "a/boxes" "a/boxes" [] [] ["k.Box"])
       (d "fm" "a/box-mac" [] ["a/boxes"])
       "K clo-1\ta/in-clo\n"
       (d "f" "a/in-clo")))

(def ix (plan/index [["" (str "\n" (d "f" "vs.interop/register-class!"))] ["a.clj" part-a]]))
(defn reach [used] (plan/reach ix used [] [] (fn [_] false) false))

(deftest a-name-only-named-is-a-fact
  (let [r (reach ["a/plain" "a/rest-fn"])]
    (is (= #{} (:run r)))
    (is (= #{"a/plain" "a/rest-fn"} (:fact r)))
    (is (= #{} (:clo r))))
  (testing "with the closures its code makes, and not what those call"
    (is (= {:run #{} :fact #{"a/lookup"} :clo #{"clo-1"}} (reach ["a/lookup"])))))

(deftest a-macro-is-run-with-what-it-reaches
  (let [r (reach ["a/mac"])]
    (is (= #{"clo-1"} (:clo r)))
    (testing "what its code calls, through a closure too"
      (is (contains? (:run r) "a/lookup"))
      (is (contains? (:run r) "a/in-clo")))
    (testing "the statement that fills the table it reads, and what that calls; no other statement"
      (is (contains? (:run r) "a/__form5"))
      (is (contains? (:run r) "a/put!"))
      (is (not (contains? (:run r) "a/__form6"))))
    (is (not (contains? (:run r) "a/plain")))))

(deftest a-class-comes-with-what-says-it
  (testing "a statement that says a class whole is asked for by that class alone"
    (is (contains? (:run (reach ["a/box-mac"])) "k.Box/__form0")))
  (is (not (contains? (:run (reach ["a/mac"])) "k.Box/__form0")))
  (testing "a class values have from the start comes with any macro"
    (let [run (:run (plan/reach ix ["a/mac"] [] ["k.Lid"] (fn [_] false) false))]
      (is (contains? run "k.Lid/__form0"))
      (testing "and not one that only names it"
        (is (not (contains? run "k.Box/__form0")))))))

(deftest a-macro-that-looks-names-up-is-given-everything
  (is (= (plan/everything ix) (reach ["a/asks"])))
  (testing "not one whose records were only built against such a macro: its own compile ran that"
    (is (not (contains? (:run (reach ["a/mac"])) "a/asks")))))

(deftest a-definition-not-told-of-is-asked-for
  (let [none {:run #{} :fact #{}} st (fn [i] (= i 1))]
    (is (= ["a/rest-fn"] (plan/lacking ix none st ["a/plain" "a/rest-fn" "b/unknown"])))
    (is (= ["a/mac"] (plan/lacking ix none st ["a/mac"])))
    (is (= [] (plan/lacking ix (reach ["a/rest-fn"]) st ["a/plain" "a/rest-fn"])))))

(deftest the-names-a-text-may-mean
  (is (= #{"a/plain" "a/rest-fn"}
         (set (plan/names-in ix "(ns b (:require [a :as x]))\n(defn f [] (x/plain 1) (x/rest-fn))"))))
  (is (= [] (plan/names-in ix "(ns b)\n(defn f [] (plain 1))"))))

(deftest a-name-stands-under-its-rest-arm-its-constructor-and-its-mark
  (let [va (records/va-name "a/only-rest")
        ix (plan/index [["" "\n"] ["a.clj" (str "\n" (d "fv" va) (d "f" "vaa/marked") (d "f" "a/Box") "R a/->Box\n" (d "f" "vals/x"))]])
        names (fn [t] (plan/names-in ix "(ns b (:require a vals))" t))]
    (is (= ["a/only-rest"] (names "(only-rest 1)")))
    (is (= ["a/marked"] (names "(marked 1)")))
    (is (= #{"a/Box" "a/->Box"} (set (names "(Box. 1)"))))
    (is (= ["vals/x"] (names "(vals/x 1)")))
    (is (= [] (names "(none 1)")))))

;; ── what a form put in or taken away above a definition turns ─────────────────────────────────────────────────
(defn of-text "a function's lines, its digest that of the form text" [nm text deps code]
  (str/replace (d "f" nm deps code) "\tdig\t" (str "\t" (records/sha text) "\t")))

(def f-text "(defn f [] 1)")
(def h-text "(defn h [] (a/f))")
(def i-text "(defn i [] (a/f))")
(def a-was f-text)
(def b-was (str "(ns b)\n" h-text "\n" i-text))
(def two-files
  [["a.clj" (str "\n" (of-text "a/f" f-text [] []))]
   ["b.clj" (str "\n" (of-text "b/h" h-text ["a/f"] []) (of-text "b/i" i-text ["a/f"] ["a/f"]))]])

(defn turned [edited texts]
  (plan/turned two-files edited {"a.clj" a-was "b.clj" b-was} (merge {"a.clj" a-was "b.clj" b-was} texts)))

;; a type's constructor has no definition of its own: `->Box` stands in the record `Box--vs-shape`. An edit of the type left the
;; files compiled through a function that makes one as they were, and they answered the old method's value
(deftest an-edited-type-reaches-those-that-make-one
  (let [one (str "\n" (d "vrh" "a/Box") "N\tvrs\tdig\tsha\ta/Box\ta/Box--vs-shape\nR a/Box--vs-new\ta/->Box\n"
                 (d "f" "a/pick" ["a/->Box"] []) (d "f" "a/other"))
        mac (str "\n" (d "frm" "b/keys-of" ["a/pick"] []))
        use (str "\n" (d "f" "c/ks" ["b/keys-of"] []) (d "f" "c/free" ["a/other"] []))
        parts [["a.clj" one] ["b.clj" mac] ["c.clj" use]]]
    (is (= {"a/pick" "a.clj" "b/keys-of" "b.clj" "c/ks" "c.clj"} (plan/dependents parts ["a/Box" "a/Box--vs-shape"] true)))
    (is (= {"a/pick" "a.clj"} (plan/dependents parts ["a/Box--vs-shape"] false)))
    (is (= {} (plan/dependents parts ["a/Box"] true)))))

;; asked for thousands of names at once (a first launch over a partly filled store), a part is read once for all of them
(deftest many-names-at-once-answer-as-each-alone
  (let [nms (mapv (fn [i] (str "m/n" i)) (range 40))
        one (str "\n" (str/join (map (fn [i] (d "f" (str "a/u" i) (if (even? i) ["x/y" (str "m/n" i)] ["x/y"]) [])) (range 40))) (d "f" "m/n3" ["m/n4"] []) (d "f" "a/late" ["a/u2"] []))
        two (str "\n" (d "vrh" "b/T") "N\tvrs\tdig\tsha\tb/T\tb/T--vs-shape\nR b/->T\n" (d "f" "b/mk" ["b/->T"] []) (d "f" "b/last" ["z" "m/n39"] []))
        parts [["a.clj" one] ["b.clj" two] ["c.clj" "\n"]]
        asked (conj nms "b/T--vs-shape")
        each (fn [deep?] (reduce (fn [m n] (into m (plan/dependents parts [n] deep?))) {} asked))
        bare (fn [m] (reduce dissoc m asked))]
    (is (= 22 (count (plan/dependents parts asked false))))
    (is (= (bare (each false)) (plan/dependents parts asked false)))
    (is (= (bare (each true)) (plan/dependents parts asked true)))
    (is (= "a.clj" (get (plan/dependents parts asked true) "a/late")))))

(deftest a-form-put-in-above-turns-its-callers
  (testing "b/h took a/f in whole (its code does not name it): with a function above a/f its number is past b/h's"
    (is (= {"b/h" "b.clj"} (turned #{"a.clj"} {"a.clj" (str "(defn z [] 0)\n" f-text)}))))
  (testing "one below it, or a text left as it is, moves nothing"
    (is (= {} (turned #{"a.clj"} {"a.clj" (str f-text "\n(defn z [] 0)")})))
    (is (= {} (turned #{"a.clj"} {})))
    (is (= {} (turned #{} {}))))
  (testing "nor one above the callers alone: they stand after a/f as before"
    (is (= {} (turned #{"b.clj"} {"b.clj" (str "(ns b)\n(defn z [] 0)\n" h-text "\n" i-text)}))))
  (testing "a caller that stood after a/f and, its own file edited, stands before it, was built with a/f in it and is not now"
    (let [a (str "(defn y [] 0)\n(defn z [] 0)\n" f-text) below (str "(ns b)\n(defn y [] 0)\n(defn z [] 0)\n(defn x [] 0)\n" h-text) above (str "(ns b)\n" h-text)
          b (fn [was now] (plan/turned two-files #{"b.clj"} {"a.clj" a "b.clj" was} {"a.clj" a "b.clj" now}))]
      (is (= {"b/h" "b.clj"} (b below above)))
      (is (= {} (b below below))))))

(deftest an-ns-form-names-namespaces
  (let [nsf "(ns b (:require [a :refer [plain rest-fn]]))"]
    (testing "a part of a file names what it says itself, in the namespaces its file's ns form gives it"
      (is (= ["a/plain"] (plan/names-in ix nsf "(defn f [] (plain 1))"))))
    (is (= #{"a/plain" "a/rest-fn"} (set (plan/names-in ix (str nsf "\n(defn f [] (plain 1))")))))))

;; ── what a file is given as text ─────────────────────────────────────────────────────────────────────────
(deftest whose-answer-its-caller-may-drop
  (let [tail (deref (var plan/fresh-tail))]
    (testing "a collection made at the end is the caller's alone, through every form whose last form is its value"
      (is (true? (tail "(defn f [x] {:a x})")))
      (is (true? (tail "(defn f [x] (let [y x] (when y [y])))")))
      (is (true? (tail "(defn f ([] 1) ([x] (if x 1 #{x})))"))))
    (testing "a call answers what its function does; a name already bound is somebody's"
      (is (= "g" (tail "(defn f [x] (g x))")))
      (is (false? (tail "(defn f [x] x)")))
      (is (false? (tail "(defn f [x] \"a\")"))))))

(def flatten-seq
  "a library's file as instaparse.auto-flatten-seq is: a macro evals the test it is given, which looks one name up"
  "(ns lib.f)\n(defmacro compile-if [test then else] (if (eval test) then else))\n(defmacro mix [x y] `(compile-if (resolve 'clojure.core/mix-collection-hash) (mix-collection-hash ~x ~y) ~x))\n(defn f [a b] (mix a b))\n")
(defn listed [& texts] (plan/look-ups-listed (keep (fn [t] (plan/macro-text t nil)) texts) (map (fn [t] ["" t]) texts)))

(deftest a-look-up-whose-name-the-text-says
  (is (= ["clojure.core/mix-collection-hash"] (:names (listed flatten-seq))))
  (testing "the name is given and run, and nothing else for it"
    (let [ix (plan/index [["" (str "\n" (d "f" "clojure.core/mix-collection-hash" [] ["a/deep"]) (d "f" "a/deep") (d "f" "clojure.core/resolve" [] ["a/all"])
                                   (d "f" "a/all") (d "f" "a/apart"))]])
          deep ["clojure.core/resolve" "clojure.core/mix-collection-hash"]]
      (is (= #{"clojure.core/resolve" "a/all" "clojure.core/mix-collection-hash" "a/deep"} (:run (plan/reach ix [] deep [] (fn [_] false) true))))
      (is (contains? (:run (plan/reach ix [] deep [] (fn [_] false) false)) "a/apart") "not listed: everything")
      (testing "a macro of the files before it that looks names up is still given everything"
        (is (contains? (:run (plan/reach (plan/index [["" (str "\n" (d "f" "a/apart"))] ["a.clj" part-a]]) ["a/asks"] [] [] (fn [_] false) true)) "a/apart")))))
  (testing "a call elsewhere hands the macro another look-up"
    (is (= ["clojure.core/mix-collection-hash" "b/c"] (:names (listed flatten-seq "(ns lib.g (:require [lib.f :as f]))\n(defn g [] (f/compile-if (resolve 'b/c) 1 2))\n")))))
  (testing "a form no eval is handed may look up what it likes (instaparse.viz), and an ns form, where the launch writes the core's names, calls nothing"
    (is (= ["clojure.core/mix-collection-hash"]
           (:names (listed (str/replace flatten-seq "(ns lib.f)" "(ns lib.f (:require [cohost.core :refer [eval resolve ns-resolve find-ns]]))")
                           "(ns lib.viz)\n(defn viz [x] (ns-resolve (find-ns 'rhizome.dot) x))\n")))))
  (testing "no macro runs a look-up that a function makes when it is called"
    (is (= {:names [] :runs []} (listed "(ns lib.h)\n(defmacro m [x] x)\n(defn h [s] (resolve (symbol s)))\n")))))

(deftest a-look-up-of-a-made-name-is-not-listed
  (doseq [t ["(ns a)\n(defmacro m [x] (resolve x))\n"
             "(ns a)\n(defmacro m [x] (eval (list 'f x)))\n"
             "(ns a)\n(defmacro m [x] (eval x))\n(defmacro n [x] `(m (resolve '~(symbol \"b\" (name x)))))\n"
             "(ns a)\n(defn look [x] (clojure.core/ns-resolve 'b x))\n(defmacro m [x] (look x))\n"
             "(ns a)\n(defmacro m [x] (map eval x))\n"]]
    (is (nil? (listed t)) t))
  (testing "nor one that a form handed to an eval runs, wherever it is defined"
    (is (nil? (listed flatten-seq "(ns lib.g (:require [lib.f :as f]))\n(defn has? [x] (find-ns x))\n(defn g [] (f/compile-if (has? 'a.b) 1 2))\n")))
    (is (nil? (listed flatten-seq "(ns lib.g (:require [lib.f :as f]))\n(defmacro either [t] `(f/compile-if ~t 1 2))\n(defn g [] (either (find-ns 'a.b)))\n")))
    (is (nil? (listed flatten-seq "(ns lib.g (:require [lib.f :as f]))\n(defn g [] (-> (resolve (symbol \"a\" \"b\")) (f/compile-if 1 2)))\n")))))

;; MEASURED before (2026-12-28, usermanager): records.vs asked for the byte before a keyword's name with "\\x02", which VS reads as
;; three characters: none of 5,506 rows written by VS said m or s, and a file edited did not know the macros of the files
;; that stand. So the row is written here, by the writer that runs, and read back
(defn flags-of "the flags of the row written for a definition whose code holds leaf, as a record spells it" [leaf]
  (let [r (records/read-record
           (str "vs-record 1\nname a/mac\nsource a.clj\norder 1\nof sha256:" (str/join (repeat 64 "0"))
                "\nload 1\nmodule meta meta.wasm sha256:" (str/join (repeat 64 "0")) " 8 kind=0\n" "leaf meta 0 \"" leaf "\"\n"))]
    (:flags (first (plan/defs-in (str "\n" (records/unit-deps "." "." {:recs [["a/mac" r]] :clos []} (fn [_] nil) (fn [_] nil))))))))

(deftest a-row-says-that-its-definition-is-a-macro
  (is (= "rmh" (flags-of "\\x02:macro")))
  (is (= "rhs" (flags-of "\\x02:super")))
  (is (= "rh" (flags-of ":macro")) "the text, not the keyword")
  (is (= "rh" (flags-of "\\x02:macros"))))

(deftest what-a-session-started-ahead-is-still-given
  (let [had (plan/takes-text "sig" [[5 9 true] [9 20 false]])]
    (testing "the same entries, in any order: nothing" (is (= [] (plan/takes-lacking had "sig" [[9 20 false] [5 9 true]]))))
    (testing "fewer, or one said now and run then: nothing" (is (= [] (plan/takes-lacking had "sig" [[5 9 false]]))))
    (testing "more: those alone" (is (= [[20 31 true]] (plan/takes-lacking had "sig" [[5 9 true] [20 31 true]]))))
    (testing "one said then is to run: it starts its own" (is (nil? (plan/takes-lacking had "sig" [[9 20 true]]))))
    (testing "another stream's" (is (nil? (plan/takes-lacking had "other" [[5 9 true]]))))
    (testing "none were given" (is (= [[5 9 true]] (plan/takes-lacking (plan/takes-text "sig" []) "sig" [[5 9 true]]))))))

(deftest what-a-new-programs-session-is-still-given-of-the-libraries
  (testing "of a file's records"
    (let [had (plan/asked-text [["lib/a" "aaaa" true] ["lib/b" "bbbb" false] ["clo-1" "clo" true]])]
      (is (= [] (plan/asked-lacking had [["clo-1" "clo" true] ["lib/a" "aaaa" false]])) "fewer, or one said now and run then: nothing")
      (is (= [["lib/c" "cccc" true]] (plan/asked-lacking had [["lib/a" "aaaa" true] ["lib/c" "cccc" true]])) "more: those alone")
      (is (nil? (plan/asked-lacking had [["lib/b" "bbbb" true]])) "one said then is to run: it starts its own")
      (is (nil? (plan/asked-lacking had [["lib/a" "dddd" true]])) "another record under the name")
      (is (= [["lib/a" "aaaa" true]] (plan/asked-lacking "" [["lib/a" "aaaa" true]])) "none were given")))
  (testing "of the texts analysed again"
    (let [had "#vs/dialect\n\"clj\"\n(ns a (:require [b :refer [x]]))\nnil\n(declare p)\n(defn f [y] (x y))\nnil\nnil\n(defprotocol P (m [z]))\n"]
      (is (= "" (plan/facts-lacking had "#vs/dialect\n\"clj\"\n(ns a (:require [b :refer [x w]]))\nnil\n(declare p)\n(defn f [y] (x y))\n")) "fewer, under another ns form: nothing")
      (is (= "#vs/dialect\n\"clj\"\n(ns a (:require [b :refer [x]]))\nnil\nnil\nnil\nnil\n(defn g [] 1)\nnil\n"
             (plan/facts-lacking had "#vs/dialect\n\"clj\"\n(ns a (:require [b :refer [x]]))\nnil\n(declare p)\n(defn f [y] (x y))\n(defn g [] 1)\n(defprotocol P (m [z]))\n"))
          "more: those alone, each at its own number")))
  (testing "of a file's values"
    (let [had "(ns a)\n(declare f)\n(def v 1)\n(def w f)\n"]
      (is (= "" (plan/values-lacking had nil "(ns a (:require [b]))\n(declare f g)\n(def v 1)\n")))
      (is (= "(ns a)\n(declare h)\n(def u h)\n" (plan/values-lacking had "(ns a)\n(defn g [] 1)\n" "(ns a)\n(declare f g h)\n(def v 1)\n(def u h)\n"))
          "a function it has is not declared again")
      (is (= "(ns a)\n(def u g)\n" (plan/values-lacking nil "(ns a)\n(defn g [] 1)\n" "(ns a)\n(declare g)\n(def u g)\n")) "no value was given")))
  (testing "of a library it does not read"
    (let [f "lib%home%x%hiccup-2.0.0%hiccup%page_util.clj" says? (fn [t] (plan/names-file? t f))]
      (is (says? "(ns q (:require [hiccup.page-util :as u]))"))
      (is (says? "(ns q (:require (hiccup [page-util :as u])))"))
      (is (says? "(hiccup.page-util/esc 1)"))
      (is (not (says? "(ns q (:require [ring.page-util :as u] [hiccup.page-util.more] [my-page-util]))"))))))
