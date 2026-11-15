(ns pkt-a5-dynamic-test
  "UP1 A5 — Clojure's Vars and metadata (2026-10-04: ^:dynamic works as in Clojure, with binding
   conveyance; *print-length* and *ns* behave dynamically). Slice 3: `binding` names each var by (var v), so a
   ^:dynamic var of any name rebinds (before: a push named the var bare and missed a def's ns/name row unless the name
   was earmuffed); clojure.core's dynamic vars exist with their roots and rebind; the printer honors *print-length*
   *print-level* *print-meta* *print-readably*; var-set / set! replace the binding in force; thread-bound? bound?
   alter-var-root with-redefs with-bindings get-thread-bindings bound-fn; *ns* is a namespace value."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

(def ^:dynamic dd 1)
(defn rdd [] dd)
(def ^:dynamic *e1* :root)
(defn re1 [] *e1*)
(def plain 10)

(deftest any-dynamic-var-rebinds
  (is (= [2 2 2] (binding [dd 2] [dd (rdd) @#'dd])))
  (is (= 1 dd))
  (is (= [:b :b] (binding [*e1* :b] [*e1* (re1)])))
  (is (= :root *e1*))
  (testing "nested bindings restore in order"
    (is (= [3 2 1] [(binding [dd 2] (binding [dd 3] dd)) (binding [dd 2] (do (binding [dd 3] dd) dd)) dd])))
  (testing "a throw leaves the binding popped"
    (is (= :caught (try (binding [dd 9] (throw (ex-info "x" {}))) (catch :default e :caught))))
    (is (= 1 dd)))
  (testing "a bound fn conveys the bindings it was made under"
    (let [f (binding [dd 5] (bound-fn [] dd))]
      (is (= 5 (f)))
      (is (= 1 dd)))))

(deftest clojure-core-dynamic-vars-have-roots
  (is (nil? *print-length*))
  (is (nil? *print-level*))
  (is (= false *print-meta*))
  (is (= true *print-readably*))
  (is (= [true false true false] [*read-eval* *print-dup* *flush-on-newline* *compile-files*]))
  (is (= "classes" *compile-path*))
  (is (map? *data-readers*))
  (is (nil? *math-context*))
  (is (= true *assert*))
  (is (= 3 (binding [*print-length* 3] *print-length*)))
  (is (nil? *print-length*))
  (is (= false (binding [*read-eval* false] *read-eval*)))
  (is (= 4 (binding [*print-length* 4] @#'*print-length*)))
  (is (nil? @#'*print-length*)))

(deftest the-printer-honors-the-print-vars
  (testing "*print-length*"
    (is (= "[1 2 ...]" (binding [*print-length* 2] (pr-str [1 2 3 4]))))
    (is (= "(1 2 ...)" (binding [*print-length* 2] (pr-str '(1 2 3 4)))))
    (is (= "{1 2, 3 4, ...}" (binding [*print-length* 2] (pr-str (sorted-map 1 2 3 4 5 6)))))
    (is (= "#{1 2 ...}" (binding [*print-length* 2] (pr-str (sorted-set 1 2 3)))))
    (is (= "(0 1 2 ...)" (binding [*print-length* 3] (pr-str (range)))) "a lazy seq is read only as far as it prints")
    (is (= "[1 2]" (binding [*print-length* 2] (pr-str [1 2]))))
    (is (= "[...]" (binding [*print-length* 0] (pr-str [1])))))
  (testing "*print-level*"
    (is (= "[1 #]" (binding [*print-level* 1] (pr-str [1 [2 [3]]]))))
    (is (= "[1 [2 #]]" (binding [*print-level* 2] (pr-str [1 [2 [3]]]))))
    (is (= "#" (binding [*print-level* 0] (pr-str [1]))))
    (is (= "[# #]" (binding [*print-level* 1] (pr-str [(sorted-map :a 1) (sorted-set 1)])))))
  (testing "*print-meta*"
    (is (= "^{:ref true} [:g]" (binding [*print-meta* true] (pr-str (with-meta [:g] {:ref true})))))
    (is (= "^{:k 1} x" (binding [*print-meta* true] (pr-str (with-meta 'x {:k 1})))))
    (is (= "[:g]" (pr-str (with-meta [:g] {:ref true})))))
  (testing "*print-readably*"
    (is (= ["a\nb" "c" "\"a\\nb\""]
           [(binding [*print-readably* nil] (pr-str "a\nb")) (binding [*print-readably* nil] (pr-str \c)) (pr-str "a\nb")]))
    (is (= "[a\nb c]" (binding [*print-readably* nil] (pr-str ["a\nb" \c]))))
    (is (= "{:k v}" (binding [*print-readably* false] (pr-str {:k "v"}))))))

(deftest var-set-and-set!-replace-the-binding
  (is (= 3 (binding [dd 2] (var-set #'dd 3) dd)))
  (is (= 3 (binding [dd 2] (set! dd 3) dd)))
  (is (= 1 dd))
  (is (= :ise (try (var-set #'dd 42) :no-throw (catch :default e :ise))) "no binding in force: Clojure's IllegalStateException")
  (is (= 1 dd))
  (testing "a core dynamic var's set! with no binding sets its root, as clojure.main binds them"
    (set! *warn-on-reflection* true)
    (is (= true *warn-on-reflection*))
    (set! *warn-on-reflection* false)
    (is (= false *warn-on-reflection*))))

(deftest thread-bound-bound-and-the-root
  (is (= [false true false] [(thread-bound? #'dd) (binding [dd 2] (thread-bound? #'dd)) (thread-bound? #'dd)]))
  (is (bound? #'dd))
  (is (bound? #'plain))
  (testing "alter-var-root replaces the root, under a binding too"
    (alter-var-root #'plain + 5)
    (is (= 15 plain))
    (is (= [7 2] [(binding [dd 7] (alter-var-root #'dd + 1) dd) dd]))
    (alter-var-root #'dd (constantly 1))
    (is (= 1 dd))))

(def redef-me 1)
(defn read-redef [] redef-me)

(deftest with-redefs-and-with-bindings
  (is (= 42 (with-redefs [redef-me 42] redef-me)))
  (is (= 42 (with-redefs [redef-me 42] (read-redef))))
  (is (= 1 redef-me))
  (is (= :c (try (with-redefs [redef-me 7] (throw (ex-info "x" {}))) (catch :default e :c))))
  (is (= 1 redef-me) "restored after a throw")
  (is (= 8 (with-redefs-fn {#'redef-me 8} (fn [] redef-me))))
  (is (= 2 (with-bindings {#'dd 2} dd)))
  (is (= 2 (with-bindings* {#'dd 2} (fn [] dd))))
  (is (= :c (try (with-bindings {#'dd 3} (throw (ex-info "x" {}))) (catch :default e :c))))
  (is (= [1 false] [dd (thread-bound? #'dd)]) "with-bindings pops its frame after a throw")
  (is (= 2 (get (binding [dd 2] (get-thread-bindings)) #'dd))))

(deftest ns-is-a-namespace
  (is (= "pkt-a5-dynamic-test" (str *ns*)))
  (is (not (map? *ns*)))
  (is (= 'pkt-a5-dynamic-test (ns-name *ns*)))
  (is (str/starts-with? (pr-str *ns*) "#object[clojure.lang.Namespace 0x") "printed as Clojure's JVM prints one")
  (is (str/ends-with? (pr-str *ns*) " \"pkt-a5-dynamic-test\"]"))
  (is (identical? *ns* (the-ns 'pkt-a5-dynamic-test)))
  (is (= "clojure.core" (str (binding [*ns* (the-ns 'clojure.core)] *ns*)))))

;; the A5 residue (2026-10-06): clojure.core/*repl* (Clojure 1.12), false outside a REPL. MEASURED before: a compile
;; error (Unable to resolve symbol: *repl*)
(deftest repl-is-false-outside-a-repl
  (is (= false *repl*))
  (is (= true (binding [*repl* true] *repl*)))
  (is (= false *repl*)))
