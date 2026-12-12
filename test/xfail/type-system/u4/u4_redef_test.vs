;; vs-test-timeout: 300
;; gaps: TS-U4.7
(ns ^{:vs/repl true} u4-redef-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.6, §2.8, §2.10) — a redefinition is held to the Var's published row
   (PLAN.md §4.1; release-model G6). TS-U4.7: alter-var-root, intern over an existing Var, and a session redefinition
   through the runtime compiler are refused when they would widen the Var's published row (its first definition's
   :vs/caps). A store whose value has an unknown row counts as the whole registry. A redefinition within the row is
   accepted and needs no re-check of callers. At a release cut, a delta within the published row checks only the
   records it touches, and a widening delta is refused without a :cap-change row.
   Red today: nothing compares a new root with the old one's reach. release.vs cut-delta (:508) re-checks the whole
   reverse closure, by name, against the library alone. And an alter-var-root inside eval does not store into a Var
   the file defined, even for a deref in the same eval form (measured on pair 95a011ef,
   docs/receipts/2026-12-12-eval-alter-var-root; not unit 4's defect, reported to the coordinator), so
   a-redefinition-within-the-row-is-accepted also waits on that fix. Its checks read through the Var: a call compiled
   before an eval unit's store keeps its old body (docs/semantics.md §Redefinition)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.release :as rel]
            [vs.toolchain.sha256 :as sha]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- refusal [f] (let [e (thrown f)] (when e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

(defn env-f [] (System/getenv "U4_REDEF_UNSET"))
(defn pure-a [] 1)
(defn pure-b [] 1)
(defn pure-c [] 1)
(defn pure-d [] 1)
(defn caller-a [] (pure-a))

(defn swap-root!
  "a store whose value's row the compiler cannot know: f is a parameter, so its row is the whole registry"
  [v f]
  (alter-var-root v (constantly f)))

(defn ^{:vs/caps #{"vsx:eval"}} eval-none [form] (eval form))

(deftest the-published-row-is-the-first-definitions
  (is (nil? (:vs/caps (meta #'pure-a))))
  (is (= #{"wasi:cli/environment"} (:vs/caps (meta #'env-f)))))

(deftest alter-var-root-cannot-widen
  (testing "a store whose row the compiler knows (env-f's published row) is refused where it is compiled"
    (let [m (refusal #(eval '(alter-var-root #'u4-redef-test/pure-a (constantly u4-redef-test/env-f))))]
      (is (has-sub m "CAP REFUSED"))
      (is (has-sub m "u4-redef-test/pure-a"))
      (is (has-sub m "wasi:cli/environment"))
      (is (has-sub m "published row #{}"))))
  (testing "a store of an unknown row is refused at the store, at run time"
    (is (has-sub (refusal #(swap-root! #'pure-a env-f)) "u4-redef-test/pure-a")))
  (testing "nothing was stored: the Var's root is still the published body (read through the Var: a call compiled
            before the store keeps its body either way, docs/receipts/2026-12-12-eval-alter-var-root)"
    (is (= 1 ((deref #'pure-a))))
    (is (= 1 (caller-a)))))

(deftest a-redefinition-within-the-row-is-accepted
  (is (some? (eval '(alter-var-root #'u4-redef-test/pure-b (constantly (fn [] 2))))))
  (testing "the store reached the Var. Read through the Var: a call compiled before an eval unit's store keeps the
            old body by the documented limit (docs/semantics.md §Redefinition)"
    (is (= 2 ((deref #'pure-b)))))
  (testing "the published row did not move"
    (is (nil? (:vs/caps (meta #'pure-b))))))

(deftest intern-cannot-widen
  (testing "intern over an existing Var is a redefinition"
    (is (has-sub (refusal #(eval '(intern 'u4-redef-test 'pure-c u4-redef-test/env-f))) "u4-redef-test/pure-c"))
    (is (= 1 (pure-c))))
  (testing "a fresh intern publishes the stored row, which must be within the ceiling in force"
    (is (has-sub (refusal #(eval-none '(intern 'u4-redef-test 'fresh-v u4-redef-test/env-f))) "wasi:cli/environment"))
    (is (var? (eval '(intern 'u4-redef-test 'fresh-w u4-redef-test/env-f))))
    (is (= #{"wasi:cli/environment"} (:vs/caps (meta (eval '(var u4-redef-test/fresh-w))))))))

(deftest a-session-redefinition-is-held-to-the-published-row
  (let [m (refusal #(eval '(defn pure-d [] (System/getenv "HOME"))))]
    (is (has-sub m "CAP REFUSED"))
    (is (has-sub m "u4-redef-test/pure-d"))
    (is (has-sub m "wasi:cli/environment")))
  (is (= 1 (pure-d)))
  (testing "within the row it is accepted"
    (eval '(defn pure-d [] 4))
    (is (= 4 (pure-d)))))

;; ── release deltas: the published row is the base image's caps line ──────────────────────────────────────────────────

(def bundle (read-string (slurp-try "test/fixtures/release/caps/bundle.edn")))

(defn- rec-text [nm leaves extra]
  (str "vs-record 1\nname " nm "\n"
       (str/join (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves))
       extra))
(defn- rec-ents [nm leaves deps extra]
  (let [d (str "records/" nm)]
    {(str d "/record") (rec-text nm leaves extra) (str d "/deps") (str (str/join "\n" deps) (if (seq deps) "\n" ""))}))

;; fixture/env may reach the environment (bundle.edn); k is pure, j calls k, h names System/getenv
(def base-ents
  (merge {"META-INF/vs/image.manifest" "records/fixture.env/j/record fn fixture.env/j\n"}
         (rec-ents "fixture.env/k" [] [] "caps\n")
         (rec-ents "fixture.env/j" ["fixture.env/k"] ["fixture.env/k"] "caps\n")
         (rec-ents "fixture.env/h" ["System/getenv"] ["System/getenv"]
                   "caps wasi:cli/environment\ncaps-direct wasi:cli/environment System/getenv\n")))
(def base-sha (sha/hex (rel/image-store base-ents)))

(defn- cut [ents rows & [cap-changes]]
  (rel/cut-delta {:base base-sha :parent base-sha :library "fixture/env" :owner-grants #{} :base-ents base-ents
                  :prior [] :bundle bundle :ents ents :rows rows :cap-changes (or cap-changes #{})}))
(defn- row [nm] [(str "records/" nm "/record") "fn" nm "base"])

(deftest a-delta-within-the-published-row-checks-only-itself
  (let [d (rel/load-delta (cut (rec-ents "fixture.env/k" [] [] "caps\n") [(row "fixture.env/k")]))]
    (is (= 1 (get-in d [:im :cap-verdict :checked])))))

(deftest a-widening-delta-is-refused-without-a-cap-change
  (let [wide (rec-ents "fixture.env/k" ["System/getenv"] ["System/getenv"]
                       "caps wasi:cli/environment\ncaps-direct wasi:cli/environment System/getenv\n")]
    (testing "within its library's caps, but wider than k's published row: refused, naming the Var and the widening"
      (let [m (refusal #(cut wide [(row "fixture.env/k")]))]
        (is (has-sub m "CAP REFUSED"))
        (is (has-sub m "fixture.env/k"))
        (is (has-sub m "published row #{}"))
        (is (has-sub m ":cap-change"))))
    (testing "with a :cap-change row it is accepted, and its callers are re-checked (the reverse closure: k and j)"
      (let [d (rel/load-delta (cut wide [(row "fixture.env/k")] #{"fixture.env/k"}))]
        (is (= 2 (get-in d [:im :cap-verdict :checked])))))))
