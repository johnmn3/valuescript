;; vs-test-timeout: 240
(ns ^{:vs/repl true} up1-compiler-macro-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 compiler/macro unit: the compiler refused too little (a recur planted
;; as a runtime throw node where Clojure refuses at compile; an unknown alias
;; deferred the same way inside fn bodies), and the macro evaluator's world
;; was missing pieces Clojure's macros rely on (`var`, a defn expansion's
;; :arglists meta, syntax-quote interning a template's def names).
;; The scenarios are the corpus rows' own programs (vendor/jolt-conformance
;; c0174 c0292 c0293 c0832 c5769 c5772 c5773), each run through load-string;
;; refusals are asserted on the compile error's message, the campaign's
;; pattern (see up1_ns_reflection_test.vs). Guards: c0830 c0831 c0833 c0834
;; (the recur family's other shapes), c0465 (already green on main; pinned). Every scenario runs through
;; load-string, which a static artifact refuses ("load-string needs the REPL", the 2026-10-06 ruling): the ns name
;; carries ^{:vs/repl true}, so `vs test` compiles this file with the REPL, as pkt_c2_eval_repl_test.vs does

(deftest recur-in-catch-body-refuses-at-compile
  (testing "c0832: a recur in a catch body crosses the try — a compile refusal, not a planted throw"
    (is (= true
           (try (load-string "(loop [i 0] (try 1 (catch Exception e (recur (inc i)))))")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "Cannot recur across try"))))))
  (testing "c0833 guard: a recur in a finally body refuses the same way"
    (is (= true
           (try (load-string "(loop [i 0] (try 1 (finally (recur (inc i)))))")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "Cannot recur across try"))))))
  (testing "c0830/c0831 guards: a recur in a try body with a catch or a finally still refuses"
    (is (= true
           (try (load-string "(loop [i 0] (if (< i 3) (try (recur (inc i)) (catch Exception e :err)) i))")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "Cannot recur across try")))))
    (is (= true
           (try (load-string "(loop [i 0] (try (recur (inc i)) (finally nil)))")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "Cannot recur across try"))))))
  (testing "c0834 guard: a recur target inside the try is its own — the fn recurs to itself"
    (is (= 15 (load-string "(try ((fn f [n acc] (if (zero? n) acc (recur (dec n) (+ acc n)))) 5 0) (catch Exception e :err))"))))
  (testing "a clause-less try is no barrier: its body's recur reaches the loop"
    (is (= 3 (load-string "(loop [i 0] (try (if (< i 3) (recur (inc i)) i)))")))))

(deftest unknown-alias-in-a-fn-body-refuses-at-compile
  (testing "c5772: an unregistered alias as a call head in a fn body"
    (is (= true
           (try (load-string "(fn [] (zzs6/join \",\" [1 2]))")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "No such namespace: zzs6"))))))
  (testing "c5773: an unregistered alias as a value in a fn body"
    (is (= true
           (try (load-string "(fn [] zzs7/join)")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "No such namespace: zzs7"))))))
  (testing "c5769: a fn body's own require makes no alias at compile time"
    (is (= true
           (try (load-string "(defn zzs3f [] (require '[clojure.set :as zzs3]) (zzs3/union #{1} #{2}))")
                :compiled
                (catch Exception e (clojure.string/starts-with? (ex-message (or (ex-cause e) e)) "No such namespace: zzs3"))))))
  (testing "guard: an alias made before the defn is the body's to use"
    (is (= "A" (load-string "(do (require '[clojure.string :as st8]) (defn up8 [] (st8/upper-case \"a\")) (up8))"))))
  (testing "guard: a top-level require then use still runs"
    (is (= "A" (load-string "(do (require '[clojure.string :as st9]) (st9/upper-case \"a\"))")))))

(deftest defn-expansion-carries-arglists-meta
  (testing "c0293: (meta (second (macroexpand-1 '(defn aq1 [x] (+ x 1))))) carries :arglists (quote ([x]))"
    (is (= '(quote ([x]))
           (:arglists (meta (second (macroexpand-1 '(defn aq1 [x] (+ x 1)))))))))
  (testing "c0293 multi-arity: every arity's params are quoted"
    (is (= '(quote ([x] [x y]))
           (:arglists (meta (second (macroexpand-1 '(defn aq2 ([x] x) ([x y] y))))))))))

(deftest macro-body-var-reads-the-defs-meta
  (testing "c0292: (var cmeta1)'s meta holds the attr-map; its :inline fn is the def's init"
    (is (= 7 (load-string "(do (defn cmeta1 {:inline (fn [x] x)} [x] x) (defmacro cemit1 [] (list (quote def) (quote zz1) (:inline (meta (var cmeta1))))) (cemit1) ((deref (resolve (quote zz1))) 7))")))))

(deftest syntax-quote-interns-a-templates-def-names
  (testing "c0174: resolve at macro time finds the var the template's def interns"
    (is (= :defined (load-string "(do (defmacro sq-lz4 [] `(do (def sq-lz-w 1) (def sq-lz-r ~@(map (fn [_] (list (quote quote) (if (resolve (quote sq-lz-w)) :defined :undefined))) [1])))) (sq-lz4) sq-lz-r)")))))

(deftest set-literal-meta-reaches-a-macro
  (testing "c0465 guard (green on main before this unit): a set literal's reader meta reaches the macro's argument"
    (is (= [true true] (load-string "(do (defmacro sfx-r [f] (list 'quote [(set? (:roles (second f))) (:replace (meta (:roles (second f))))])) (sfx-r (x {:roles ^:replace #{:user}})))")))))
