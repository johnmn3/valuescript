;; vs-test-timeout: 300
;; gaps: TS-U4.9 TS-U4.10
(ns ^{:vs/repl true} u4-constraints-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.4, §2.8) — constraints are refinements of a ceiling (PLAN.md §4.1:
   the capability plan's attenuation wrappers, docs/bazel-plan/cap-p1/PHASE1-STATUS.md:87, made types).
   TS-U4.9: a filesystem ceiling narrowed to a path prefix. A literal path outside it is a compile error. A computed
   path outside it is refused at the call, before any read; `..` and a sibling that only shares the string prefix
   are outside. A path inside passes the guard. The ceiling algebra only narrows, and a grant's ceiling equals what
   its minted Roots grant.
   TS-U4.10: ^:no-alloc flows through eval. An eval inside a ^:no-alloc definition runs a form that does not
   allocate, and refuses, by name, one that does.
   Red today: vs.cap has no ceiling, narrow or grant->ceiling (it holds the registry and protocols only,
   cap.vs:1-7), nothing checks a path against a prefix, and ^:no-alloc does not exist (no hit in src/vs)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.types.caps :as caps]
            [vs.host.roots :as roots]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- refusal [f] (let [e (thrown f)] (when e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

;; ── the algebra ──────────────────────────────────────────────────────────────────────────────────────────────────────

(deftest narrow-only-narrows
  (let [a (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp"]} "wasi:cli/stdout" true})
        b (cap/ceiling {"wasi:filesystem/types" {:under ["/tmp/u4" "/home"]} "wasi:cli/environment" true})]
    (testing "the meet keeps the keys in both, and the prefixes of one that lie under a prefix of the other"
      (is (= {"wasi:filesystem/types" {:under ["/tmp/u4"]}} (cap/narrow a b)))
      (is (= (cap/narrow a b) (cap/narrow b a))))
    (testing "top is the identity, and narrowing twice is narrowing once"
      (is (= a (cap/narrow a cap/top)))
      (is (= (cap/narrow a b) (cap/narrow (cap/narrow a b) b))))
    (testing "a constraint survives every meet"
      (is (true? (:vs/no-alloc (cap/narrow (cap/ceiling {:vs/no-alloc true "wasi:cli/stdout" true}) cap/top)))))
    (testing "within?: a row's labels against a ceiling"
      (is (cap/within? {:caps #{"wasi:cli/stdout"} :cons #{}} a))
      (is (not (cap/within? {:caps #{"wasi:cli/environment"} :cons #{}} a)))
      (is (not (cap/within? {:caps #{} :cons #{:alloc}} (cap/ceiling {:vs/no-alloc true}))))))
  (testing "a set is shorthand; an unknown name is refused, never ignored"
    (is (= {"wasi:cli/stdout" true} (cap/ceiling #{"wasi:cli/stdout"})))
    (is (has-sub (refusal #(cap/ceiling #{"wasi:nope/nope"})) "wasi:nope/nope"))))

(deftest grant-ceiling-matches-the-minted-roots
  (doseq [g [{:clock :system :random :system :stdio true}
             {:env :inherit}
             {:clock :system}]]
    (is (= (roots/granted-caps (roots/roots-from-grant g :wasi)) (set (keys (cap/grant->ceiling g)))) (pr-str g)))
  (testing "a grant's :dirs become the filesystem's :under, at the guest paths the program sees (roots.vs dirs-from-grant)"
    (is (= {:under ["/data"]} (get (cap/grant->ceiling {:dirs {"/srv/x" {:guest "/data"}}}) "wasi:filesystem/types")))))

;; ── TS-U4.9: a path-prefix attenuation ───────────────────────────────────────────────────────────────────────────────

(def fs-u4 {"wasi:filesystem/types" {:under ["/tmp/u4"]} "wasi:filesystem/preopens" true})

(deftest a-literal-path-outside-is-a-compile-error
  (let [src (fn [p] (str "(ns u4c.lit)\n(defn ^{:vs/caps " (pr-str fs-u4) "} rd [] (slurp " (pr-str p) "))\n"))]
    (let [m (refusal #(caps/compile-check (src "/etc/hosts") {}))]
      (is (has-sub m "CONSTRAINT REFUSED"))
      (is (has-sub m "\"/etc/hosts\""))
      (is (has-sub m ":under [\"/tmp/u4\"]")))
    (is (map? (caps/compile-check (src "/tmp/u4/a.txt") {})))))

(defn ^{:vs/caps {"wasi:filesystem/types" {:under ["/tmp/u4"]} "wasi:filesystem/preopens" true}} rd [p] (slurp p))

(deftest a-path-outside-the-prefix-is-refused-at-the-call
  (doseq [p ["/etc/passwd" "/tmp/u4/../../etc/passwd" "/tmp/u4x/a.txt" "/tmp"]]
    (let [m (refusal #(rd p))]
      (is (has-sub m "CONSTRAINT REFUSED") p)
      (is (has-sub m "outside :under") p)
      (is (has-sub m "u4-constraints-test/rd") p))))

(deftest a-path-inside-the-prefix-runs
  (testing "the guard passes and the read is attempted: a missing file is the read's own error, not a refusal"
    (let [m (refusal #(rd "/tmp/u4/no-such-file.txt"))]
      (is (not (has-sub m "CONSTRAINT REFUSED")))
      (is (has-sub m "no-such-file.txt"))))
  (testing "a path that normalises back inside the prefix is inside"
    (is (not (has-sub (refusal #(rd "/tmp/u4/x/../no-such-file.txt")) "CONSTRAINT REFUSED")))))

;; ── TS-U4.10: ^:no-alloc through eval ────────────────────────────────────────────────────────────────────────────────

(defn plain-inc [x] (inc x))

(defn ^:no-alloc ^{:vs/caps #{"vsx:eval"}} eval-na [form] (eval form))

(deftest no-alloc-eval
  (testing "a form proved not to allocate runs"
    (is (= 3 (eval-na '(+ 1 2))))
    (is (= 6 (eval-na '(u4-constraints-test/plain-inc 5)))))
  (testing "a form that allocates is refused by name, before it runs"
    (let [m (refusal #(eval-na '(vector 1 2)))]
      (is (has-sub m "CONSTRAINT REFUSED: eval in u4-constraints-test/eval-na allocates under ^:no-alloc"))
      (is (has-sub m "(vector 1 2)"))))
  (testing "outside the ^:no-alloc frame the same form runs"
    (is (= [1 2] (eval '(vector 1 2))))))
