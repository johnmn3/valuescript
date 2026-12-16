;; vs-test-timeout: 300
;; gaps: TS-U4.3 TS-U4.4 TS-U4.5
(ns u4-static-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.4, §2.5, §2.9, §2.10) — declared ceilings, checked at compile time.
   TS-U4.3 (release-model G4): a definition, namespace or library ceiling refuses a body whose row exceeds it, naming
   the capability, the ceiling's source and the call path. A pure library's inferred set is empty, not
   toolchain/vs-lib.vs's 12-name vs-baseline. Rebinding a ^:vs/host-bound Var is refused (cap.vs:462's \"Phase 3\").
   TS-U4.4: docs/examples/caps is refused at compile time, not only at startup, once its grant is declared.
   TS-U4.5 (G9): every program starts with the grant check, emitted as the image's own .vs (vs.host.roots/start!).
   Red today: vs.analyzer/caps-compile-check and :vs/caps / :vs/grant do not exist. Nothing refuses a capability at compile time, and
   check-world! runs only when a program calls it (roots.vs:204, host.vs:197)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.analyzer :as an]
            [vs.host.roots :as roots]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- thrown-msg [f] (let [e (thrown f)] (when e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

(def bundle (read-string (slurp-try "test/fixtures/release/caps/bundle.edn")))

;; ── TS-U4.3: the definition, namespace and library ceilings ──────────────────────────────────────────────────────────

(deftest a-definition-over-its-ceiling-is-a-compile-error
  (let [src (str "(ns u4s.a)\n"
                 "(defn g [] (System/getenv \"HOME\"))\n"
                 "(defn ^{:vs/caps #{}} f [] (g))\n")
        e (thrown #(an/caps-compile-check src {}))
        m (ex-message e)]
    (is (has-sub m "CAP REFUSED: u4s.a/f reaches wasi:cli/environment outside its ceiling"))
    (is (has-sub m "^{:vs/caps"))
    (is (has-sub m "path u4s.a/f -> u4s.a/g -> System/getenv"))
    (is (= :capability (:vs/refused (ex-data e))))
    (is (= "wasi:cli/environment" (:capability (ex-data e))))
    (is (= ["u4s.a/f" "u4s.a/g" "System/getenv"] (:path (ex-data e))))))

(deftest a-fn-literal-ceiling-holds
  (let [src (str "(ns u4s.lit)\n"
                 "(def clock ^{:vs/caps #{}} (fn [] (System/nanoTime)))\n")]
    (is (has-sub (thrown-msg #(an/caps-compile-check src {})) "wasi:clocks/monotonic-clock"))))

(deftest the-namespace-ceiling-holds
  (let [src (str "(ns ^{:vs/caps #{\"wasi:cli/environment\"}} u4s.b)\n"
                 "(defn ok [] (System/getenv \"HOME\"))\n"
                 "(defn h [] (System/currentTimeMillis))\n")
        m (thrown-msg #(an/caps-compile-check src {}))]
    (is (has-sub m "CAP REFUSED: u4s.b/h reaches wasi:clocks/wall-clock outside its ceiling (ns u4s.b)"))
    (is (has-sub m "path u4s.b/h -> System/currentTimeMillis")))
  (testing "a definition may narrow its namespace's ceiling, never widen it"
    (let [src (str "(ns ^{:vs/caps #{}} u4s.c)\n"
                   "(defn ^{:vs/caps #{\"wasi:cli/environment\"}} f [] (System/getenv \"HOME\"))\n")]
      (is (has-sub (thrown-msg #(an/caps-compile-check src {})) "CAP REFUSED: u4s.c/f reaches wasi:cli/environment")))))

(deftest the-library-caps-file-is-the-ceiling
  (testing "G4 by name: fixture/pure's caps file holds #{} and its namespace names System/getenv"
    (let [src (str "(ns fixture.pure)\n"
                   "(defn g [] (System/getenv \"HOME\"))\n"
                   "(defn f [] (g))\n")
          m (thrown-msg #(an/caps-compile-check src {:bundle bundle}))]
      (is (has-sub m "CAP REFUSED: fixture.pure/g reaches wasi:cli/environment outside its ceiling (library fixture/pure"))
      (is (has-sub m "path fixture.pure/g -> System/getenv"))))
  (testing "the same source in fixture/env, whose caps file holds the environment, compiles"
    (let [src (str "(ns fixture.env)\n"
                   "(defn h [] (System/getenv \"HOME\"))\n")]
      (is (= #{"wasi:cli/environment"} (:caps (get (:rows (an/caps-compile-check src {:bundle bundle})) "fixture.env/h"))))))
  (testing "a namespace no library owns is refused when a bundle is given"
    (is (has-sub (thrown-msg #(an/caps-compile-check "(ns nobody.owns) (defn f [] 1)\n" {:bundle bundle}))
                 "nobody.owns"))))

(def vs-baseline
  "toolchain/vs-lib.vs:81-84 as read at main 73cc31ba0f2: the fixed set every VS library is given today"
  #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout"
    "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types"
    "wasi:io/poll" "wasi:io/streams" "wasi:random/random"})

(deftest a-pure-library-is-pure
  (let [src (str "(ns u4s.purelib)\n"
                 "(defn add [a b] (+ a b))\n"
                 "(defn twice [f x] (f (f x)))\n"
                 "(defn total [xs] (reduce add 0 xs))\n")
        r (an/caps-compile-check src {})]
    (is (= #{} (:caps (:ns-row r))))
    (is (not= vs-baseline (:caps (:ns-row r)))))
  (testing "the scaffold no longer writes the baseline"
    (is (not (has-sub (slurp-try "toolchain/vs-lib.vs") "(def ^:private vs-baseline")))))

(deftest within-the-ceiling-compiles
  (let [src (str "(ns ^{:vs/caps #{\"wasi:cli/environment\" \"wasi:clocks/wall-clock\"}} u4s.d)\n"
                 "(defn ^{:vs/caps #{\"wasi:cli/environment\"}} env [] (System/getenv \"HOME\"))\n"
                 "(defn now [] (System/currentTimeMillis))\n"
                 "(defn both [] [(env) (now)])\n")
        r (an/caps-compile-check src {})]
    (is (= #{"wasi:cli/environment" "wasi:clocks/wall-clock"} (:caps (get (:rows r) "u4s.d/both"))))))

(deftest rebinding-a-host-bound-var-is-refused
  (doseq [body ["(binding [vs.cap/*ceiling* vs.cap/top] (eval '(System/exit 0)))"
                "(alter-var-root #'vs.cap/*ceiling* (constantly vs.cap/top))"
                "(alter-var-root #'vs.cap/*roots* (constantly nil))"
                "(with-redefs [vs.cap/*ceiling* vs.cap/top] 1)"]]
    (let [m (thrown-msg #(an/caps-compile-check (str "(ns u4s.e)\n(defn f [] " body ")\n") {}))]
      (is (has-sub m "a host-bound Var") body)
      (is (has-sub m "u4s.e/f") body))))

;; ── TS-U4.4: docs/examples/caps, refused at compile time ─────────────────────────────────────────────────────────────

(def example-grant "{:clock :system :random :system :stdio true}")

(def example-src
  "the example as committed, with its grant declared on its ns (step 11 commits exactly this; until then it is added)"
  (let [s (slurp-try "docs/examples/caps/src/caps/main.vs")]
    (if (has-sub s ":vs/grant")
      s
      (str/replace s "(ns caps.main" (str "(ns ^{:vs/grant " example-grant "} caps.main")))))

(deftest the-caps-example-is-refused-at-compile-time
  (testing "the example as written compiles under its own grant"
    (is (map? (an/caps-compile-check example-src {:entry? true}))))
  (testing "a definition that reaches the HTTP client is a compile error naming the capability, before anything runs"
    (let [src (str (str/replace example-src "[vs.host.roots :as roots]" "[vs.host.roots :as roots] [vs.cap :as cap]")
                   "\n(defn get-page [c req] (cap/send-request c req))\n")
          m (thrown-msg #(an/caps-compile-check src {:entry? true}))]
      (is (has-sub m "CAP REFUSED: caps.main/get-page reaches wasi:http/outgoing-handler outside its ceiling (grant of caps.main)"))
      (is (has-sub m "path caps.main/get-page -> vs.cap/send-request"))))
  (testing "the README's run-time refusal remains, and is now also the compiler's: a literal required set outside the grant"
    (let [src (str example-src "\n(defn ask [] (roots/check-world! #{\"wasi:sockets/tcp\"} r #{}))\n")]
      (is (map? (an/caps-compile-check src {:entry? true}))
          "check-world! takes data: asking is not reaching, so this still compiles"))))

;; ── TS-U4.5: the startup check is every program's own (G9) ───────────────────────────────────────────────────────────

(deftest every-program-starts-with-the-grant-check
  (testing "no grant declared: the program's row and nil"
    (let [r (an/caps-compile-check "(ns u4s.main)\n(println (System/getenv \"HOME\"))\n" {:entry? true})
          p (:prelude r)]
      (is (= 'vs.host.roots/start! (first p)))
      (is (= (list 'quote (:caps (:ns-row r))) (second p)))
      (is (contains? (:caps (:ns-row r)) "wasi:cli/environment"))
      (is (= (list 'quote nil) (nth p 2)))))
  (testing "a declared grant is carried as written"
    (let [r (an/caps-compile-check "(ns ^{:vs/grant {:clock :system}} u4s.main2)\n(System/currentTimeMillis)\n" {:entry? true})]
      (is (= (list 'quote {:clock :system}) (nth (:prelude r) 2)))))
  (testing "a program over its declared grant does not compile at all"
    (is (has-sub (thrown-msg #(an/caps-compile-check "(ns ^{:vs/grant {:clock :system}} u4s.main3)\n(System/getenv \"HOME\")\n"
                                                  {:entry? true}))
                 "wasi:cli/environment"))))

(deftest start-refuses-before-the-first-form
  (testing "the pure half: the grant's ceiling, or the refusal in check-world!'s shape"
    (is (= (cap/grant->ceiling {:clock :system :stdio true})
           (roots/check-start #{"wasi:clocks/wall-clock"} {:clock :system :stdio true} #{})))
    (let [e (thrown #(roots/check-start #{"wasi:http/outgoing-handler"} {:clock :system :stdio true} #{}))]
      (is (has-sub (ex-message e) "program requires"))
      (is (= "missing-grant" (:code (ex-data e))))
      (is (= "wasi:http/outgoing-handler" (:capability (ex-data e))))))
  (testing "a host that announced its ops must serve every family the row needs (check-announced!'s rule, host.vs:223)"
    (is (= "missing-family" (:code (ex-data (thrown #(roots/check-start #{"wasi:keyvalue/store"} nil #{:timer})))))))
  (testing "no grant and no announcement: the ceiling is the whole registry"
    (is (= cap/top (roots/check-start #{"wasi:cli/environment"} nil #{}))))
  (testing "start! refuses before it sets the root ceiling: the ceiling in force is unchanged"
    (let [before cap/*ceiling*]
      (is (thrown #(roots/start! #{"wasi:http/outgoing-handler"} {:clock :system})))
      (is (= before cap/*ceiling*))))
  (testing "this test program itself started under a ceiling (its prelude ran)"
    (is (some? cap/*ceiling*))))
