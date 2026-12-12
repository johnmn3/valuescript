;; vs-test-timeout: 300
;; gaps: TS-U4.6 TS-U4.11
(ns ^{:vs/repl true} u4-eval-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.7, §2.8) — the ceiling travels with eval and the by-name resolvers
   (PLAN.md §4.1; release-model G5). This ns carries ^{:vs/repl true}, so `vs test` compiles it with the runtime
   compiler, as test/vs/pkt_c2_eval_repl_test.vs is compiled.
   TS-U4.6 (G5): an eval runs within the ceiling in force and is refused, by name, before any part of the form runs,
   when the form's row exceeds it. Authority narrows through every eval and never widens. The ceiling holds through
   an undeclared (effect-polymorphic) evaluator, a nested eval, a future, and a closure that escapes the narrow frame.
   resolve, ns-resolve, requiring-resolve and find-var answer a Var only when its published row is within the ceiling.
   TS-U4.11: the runtime compiler's added cost per eval. One caps-admit-form! per eval, and the time it takes, are
   printed as EVAL-CEILING-COST.
   Red today: :vs/caps and vs.analyzer/caps-admit-form! do not exist, and nothing reads vs.cap/*ceiling* (step 2
   built the Var). session.vs runtime-compiler (:1148) runs any form, and
   core.vs prog-h-ns-resolve (:13443) answers any Var."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.analyzer :as an]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- msgs
  "every message on e's cause chain, joined: a refusal inside a future arrives as an ExecutionException's cause"
  [e]
  (loop [e e acc ""] (if (nil? e) acc (recur (ex-cause e) (str acc " | " (ex-message e))))))
(defn- refusal [f] (let [e (thrown f)] (when e (msgs e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def hits (atom 0))

(defn plain [x] (inc x))
(defn reads-env [] (System/getenv "U4_EVAL_UNSET"))

(defn ^{:vs/caps #{"vsx:eval"}} eval-none [form] (eval form))
(defn ^{:vs/caps #{"vsx:eval" "wasi:cli/environment"}} eval-env [form] (eval form))
(defn ev-poly [form] (eval form))                                     ;; no ceiling: runs under its caller's
(defn ^{:vs/caps #{"vsx:eval"}} narrow-caller [form] (ev-poly form))
(defn ^{:vs/caps #{"vsx:eval" "vsx:threads"}} in-future [form] @(future (eval form)))
(defn ^{:vs/caps #{"vsx:eval"}} make-evaluator [] (fn [form] (eval form)))
(defn ^{:vs/caps #{"vsx:eval"}} load-none [s] (load-string s))
(defn ^{:vs/caps #{"vsx:eval"}} load-file-none [p] (load-file p))

(def env-form '(do (System/getenv "U4_EVAL_UNSET") :ran))

(deftest an-eval-within-its-ceiling-runs
  (is (= 3 (eval-none '(+ 1 2))))
  (is (= 6 (eval-none '(u4-eval-test/plain 5))))
  (is (= :ran (eval-env env-form)))
  (testing "this program declares no grant, so its top level runs under the whole registry"
    (is (= cap/top cap/*ceiling*))
    (is (= :ran (eval env-form)))))

(deftest an-eval-over-its-ceiling-is-refused-before-it-runs
  (reset! hits 0)
  (let [m (refusal #(eval-none '(do (swap! u4-eval-test/hits inc) (System/getenv "HOME"))))]
    (is (has-sub m "CAP REFUSED: eval"))
    (is (has-sub m "wasi:cli/environment"))
    (is (has-sub m "System/getenv"))
    (testing "no part of the form ran: a single eval is admitted whole (PLAN.md §9 point 6)"
      (is (= 0 @hits))))
  (testing "a by-name call inside the form reaches its callee's published row"
    (is (has-sub (refusal #(eval-none '(u4-eval-test/reads-env))) "wasi:cli/environment")))
  (testing "a refusal is the compiler's: Clojure's CompilerException, catchable, never a trip"
    (is (has-sub (refusal #(eval-none '(System/exit 3))) "wasi:cli/exit"))))

(deftest a-narrower-ceiling-narrows
  (testing "an undeclared evaluator runs under its caller's ceiling"
    (is (= :ran (ev-poly env-form)))
    (is (has-sub (refusal #(narrow-caller env-form)) "wasi:cli/environment")))
  (testing "the ceiling in force inside a declared frame is the meet, never the declaration alone"
    (is (= (cap/narrow cap/top (cap/ceiling #{"vsx:eval"}))
           (eval-none 'vs.cap/*ceiling*)))))

(deftest nested-eval-narrows-again
  (testing "an eval inside an evaluated form runs under the ceiling the outer eval ran under"
    (is (has-sub (refusal #(eval-none '(eval '(System/getenv "HOME")))) "wasi:cli/environment")))
  (testing "a narrower frame reached from a wider eval narrows it"
    (is (has-sub (refusal #(eval-env '(u4-eval-test/eval-none '(System/getenv "HOME")))) "wasi:cli/environment")))
  (testing "no evaluated form can widen: rebinding the ceiling in an eval is refused"
    (is (has-sub (refusal #(eval-none '(binding [vs.cap/*ceiling* vs.cap/top] (System/getenv "HOME"))))
                 "a host-bound Var"))))

(deftest a-future-carries-its-ceiling
  (is (= 3 (in-future '(+ 1 2))))
  (testing "the body runs on another thread under the conveyed binding (core.vs prog-h-convey), not the root"
    (is (has-sub (refusal #(in-future '(System/getenv "HOME"))) "wasi:cli/environment"))))

(deftest an-escaping-closure-keeps-its-ceiling
  (let [ev (make-evaluator)]
    (is (= 3 (ev '(+ 1 2))))
    (testing "called from this wider top level, the closure still evaluates under its lexical ceiling"
      (is (has-sub (refusal #(ev '(System/getenv "HOME"))) "wasi:cli/environment")))))

(deftest load-string-and-load-file-are-checked-per-form
  (is (= 3 (load-none "(+ 1 2)")))
  (reset! hits 0)
  (let [m (refusal #(load-none "(swap! u4-eval-test/hits inc) (System/getenv \"HOME\") (swap! u4-eval-test/hits inc)"))]
    (is (has-sub m "wasi:cli/environment"))
    (testing "forms run one at a time, as Clojure's load: the first ran, the refused one and those after it did not"
      (is (= 1 @hits))))
  (testing "load-file goes through the same check (the caps example writes stdout and exits)"
    (let [m (or (refusal #(load-file-none "docs/examples/caps/src/caps/main.vs"))
                (refusal #(load-file-none "/docs/examples/caps/src/caps/main.vs")))]
      (is (has-sub m "CAP REFUSED")))))

(deftest by-name-reach-is-held-to-the-ceiling
  (testing "at the top level (the whole registry) every Var resolves"
    (is (var? (resolve 'u4-eval-test/reads-env)))
    (is (var? (find-var 'u4-eval-test/reads-env))))
  (testing "under a narrow ceiling a Var whose published row is outside it is refused by name, never answered nil"
    (doseq [form ['(resolve 'u4-eval-test/reads-env)
                  '(ns-resolve 'u4-eval-test 'reads-env)
                  '(requiring-resolve 'u4-eval-test/reads-env)
                  '(find-var 'u4-eval-test/reads-env)]]
      (let [m (refusal #(eval-none form))]
        (is (has-sub m "CAP REFUSED") (pr-str form))
        (is (has-sub m "u4-eval-test/reads-env") (pr-str form))
        (is (has-sub m "wasi:cli/environment") (pr-str form)))))
  (testing "a Var within the ceiling resolves, and calling it through the Var runs"
    (is (= 2 (eval-none '((deref (resolve 'u4-eval-test/plain)) 1)))))
  (testing "the published row the check reads is the Var's own metadata"
    (is (= #{"wasi:cli/environment"} (:vs/caps (meta #'reads-env))))
    (is (nil? (:vs/caps (meta #'plain))))))

(deftest the-check-reads-summaries-once-per-eval
  (let [n 200
        c0 @an/caps-checks
        t0 (System/nanoTime)
        _ (dotimes [_ n] (eval-none '(u4-eval-test/plain 1)))
        t1 (System/nanoTime)
        c1 @an/caps-checks]
    (testing "one admit-form! per eval: callees' rows are read from their published rows, not re-inferred"
      (is (= n (- (:n c1) (:n c0)))))
    (println (str "EVAL-CEILING-COST: n=" n
                  " eval-ns=" (quot (- t1 t0) n)
                  " check-ns=" (quot (- (:ns c1) (:ns c0)) n)))
    (is (<= (- (:ns c1) (:ns c0)) (- t1 t0)) "the check's time is part of the eval's")))
