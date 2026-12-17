(ns wave2-gate-test
  "Wave-2 gate harness for W2-C: a scripted REPL session over the miniature
   fixture (test/fixtures/build/mini, plan §4.2) produces an exact expected
   action log, and a second identical session is all cache hits — proven by
   parsing the log, not by inspecting engine or CAS state.

   Files:
     test/vs/build/miniature-session.edn     — the scripted session (units, build steps, :repl payloads)
     test/vs/build/EXPECTED-action-log.txt   — exact run-1 log lines (the contract)
     test/vs/build/wave2_gate_test.vs        — this test

   How W2-C runs it (from the tree root, wasmtime leg):

       VS_ENGINE=wasmtime bin/vs test -v 'test/vs/build/wave2_gate_test\\.vs$'

   SESSION DRIVER. A driver is a map with:
     :open  [opts] -> session     opts is {:cas-root <path>}
     :run   [session] -> session  apply miniature-session.edn once; the session then has a log
     :log   [session] -> [row]    Bazel-shaped {:label :key :tier :outcome :ms} in plan order

   `engine-driver` (the default, bound to `driver`) is the W2-B reference:
   vs.build-engine + a W2-A disk-tier, so a fresh session 2 is served from
   the CAS when :actions is empty. W2-C plugs in by rebinding `driver` to a
   map whose :run feeds the same script (or its :repl payloads) through
   vs.toolchain.repl-build / vs.session-hook (open!, plan, lookups, done!)
   and whose :log returns the full log rows (not abbreviated ACT lines).
   This branch does not merge or edit W2-C sources; the hook is not required here.

   The EXPECTED keys are engine B keys over the REAL fixture files:
   mini.core 685f3ee9… (Coordinator 12:20 ET), mini.app a0338f80… (re-derived 2026-12-12
   when the fixture left the language marker, UN N.4.6; the published 4df24fa7… was the marked text's).
   They require the real file unit-digests plus the VS-leg set-action fields
   (see miniature-session.edn). The Wave-2 synthetic placeholders
   \"core-1\"/\"app-1\" with nil :rule/:tool/:cmd (keys 54dd4395… / 82f95ed6…,
   and the still-older 04ffeab2… / 54dd4395…) are not the fixture's keys.
   New namespace: no records."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.build-engine :as eng]
            [vs.toolchain.build-cas :as cas]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.repl-build :as rb]))

(def session-path "test/vs/build/miniature-session.edn")
(def expected-path "test/vs/build/EXPECTED-action-log.txt")
(def cas-root "/.vs-src-test/build-wave2-gate")

(def want-core "685f3ee93e39c5afc1dd612a283eaa9e1f8b16b269cb95e91090050a88f75379")
(def want-app  "a0338f801061911b3cc0b36b4492302ffad8af5a3cf268d0865aa7aac5fd3c03")

(defn- read-text
  "the file at p as a string, or nil if it is missing"
  [p]
  (let [r (wasi/path-read p)]
    (if (number? r) nil r)))

(defn- log-text
  "the exact action-log file body for rows: one pr-str line each, trailing newline"
  [rows]
  (apply str (map (fn [e] (str (pr-str e) "\n")) rows)))

(defn- parse-log
  "rows parsed from an action-log file body (one EDN map per non-blank line)"
  [s]
  (let [ls (filter (fn [l] (not= l "")) (clojure.string/split (or s "") "\n"))]
    (mapv read-string ls)))

(defn- rm-rf!
  "remove file or directory p, recursively; missing is fine"
  [p]
  (let [r (wasi/path-filestat p)]
    (cond (number? r) nil
          (= 3 (.charCodeAt r 16)) (do (doseq [n (or (cas/list-dir p) [])] (rm-rf! (str p "/" n)))
                                       (wasi/path-remove-directory p))
          :else (wasi/path-unlink-file p))))

(defn- load-script
  "the scripted session map from miniature-session.edn"
  []
  (read-string (read-text session-path)))

(defn- file-unit-digest
  "W1-B unit-digest of one source file's bytes"
  [path]
  (bk/unit-digest {:unit :ns :sister :vs :records [] :srcs [(bk/bytes-digest (read-text path))]}))

(defn- file-src-digest
  "bytes-digest of one source file"
  [path]
  (bk/bytes-digest (read-text path)))

(defn- units-named
  "the script units whose :id is in ids"
  [script ids]
  (let [want (set ids)]
    (filterv (fn [u] (contains? want (:id u))) (:units script))))

(defn- resolve-digests
  "the :digests map for a step: either told, or unit-digest of each dirty unit's :source file"
  [script step]
  (if (= :from-file (:digests step))
    (into {} (map (fn [u] [(:id u) (file-unit-digest (:source u))]) (units-named script (:dirty step))))
    (or (:digests step) {})))

(defn- resolve-src
  "the :src map for a step: either told, or bytes-digest of each dirty unit's :source file"
  [script step]
  (if (= :from-file (:src step))
    (into {} (map (fn [u] [(:source u) (file-src-digest (:source u))]) (units-named script (:dirty step))))
    (or (:src step) {})))

(defn- graph-from-script
  "the W2-B unit graph for the script's :units (ids, kinds, optional starting digests, deps, :action).
   :source is recorded on the unit when present; the action key uses :action and the unit digest, not the path string
   except as :cmd in :action."
  [script]
  (let [g (reduce (fn [g u]
                    (let [g (eng/add-unit g (:id u) (or (:kind u) :ns))
                          g (if (:digest u) (eng/set-digest g (:id u) (:digest u)) g)
                          g (if (:source u) (eng/set-source g (:id u) (:source u)) g)
                          g (if (:action u) (eng/set-action g (:id u) (:action u)) g)]
                      g))
                  (eng/empty-graph)
                  (:units script))]
    (reduce (fn [g u]
              (reduce (fn [g d] (eng/add-dep g (:id u) d)) g (or (:deps u) [])))
            g
            (:units script))))

(defn- apply-step
  "graph after one :edit/:build step (dirty set, sources, digests), then settle-plan at ms 0"
  [g script step]
  (let [r (eng/edit g (set (:dirty step)) (resolve-src script step) (resolve-digests script step))]
    (eng/settle-plan (:graph r) (:plan r) 0)))

(def engine-driver
  "reference driver: vs.build-engine over an optional W2-A disk-tier at :cas-root.
   Session 1 records :built manifests; a later :open with the same root and a
   fresh graph (empty :actions) is served from cas/get-manifest."
  {:open (fn [opts]
           (let [root (or (:cas-root opts) cas-root)]
             {:cas-root root :cas (cas/disk-tier root)}))
   :run (fn [session]
          (let [script (load-script)
                g0 (assoc (graph-from-script script) :cas (:cas session))
                g (reduce (fn [g step] (apply-step g script step)) g0 (:steps script))]
            (assoc session :log (:log g))))
   :log (fn [session] (:log session))})

(def repl-build-driver
  "W2-C's driver: the toolchain-side REPL entry point vs.toolchain.repl-build/script-run! (at the build REPL:
   script-run! over this file read as EDN, with :cas the root) — engine B and the CAS
   tiers; a new :open is a new REPL (tier 1 empty), so run 2 is served from tier 2"
  {:open (fn [opts] {:cas-root (or (:cas-root opts) cas-root)})
   :run (fn [session] (assoc session :log (:log (rb/script-run! (load-script) {:cas (:cas-root session)}))))
   :log (fn [session] (:log session))})

(def driver
  "the driver this harness runs: W2-C rebinds it to repl-build-driver (engine-driver stays the W2-B reference)"
  repl-build-driver)

(defn- run-once
  "one scripted session opened at cas-root (the root is not emptied here)"
  [root]
  (let [d driver
        s ((:run d) ((:open d) {:cas-root root}))]
    ((:log d) s)))

(defn- run-twice
  "two identical sessions: a fresh CAS, run 1, then a new session on the same CAS (simulating a new REPL)"
  []
  (rm-rf! cas-root)
  (let [log1 (run-once cas-root)
        log2 (run-once cas-root)]
    (rm-rf! cas-root)
    {:log1 log1 :log2 log2}))

(deftest wave2-gate-scripted-session
  (let [r (run-twice)
        expected (read-text expected-path)
        text1 (log-text (:log1 r))
        text2 (log-text (:log2 r))
        parsed1 (parse-log text1)
        parsed2 (parse-log text2)
        parsed-exp (parse-log expected)]
    (testing "run 1 matches the expected action log exactly (file bytes / lines)"
      (is (some? expected))
      (is (= expected text1))
      (is (= 2 (count parsed-exp)))
      (is (= 'mini.core (:label (nth parsed1 0))))
      (is (= 'mini.app (:label (nth parsed1 1))))
      (is (= want-core (:key (nth parsed1 0))))
      (is (= want-app (:key (nth parsed1 1))))
      (is (not (some (fn [e] (= 'mini.unused (:label e))) parsed1)))
      (is (not (clojure.string/includes? expected "mini.unused"))))
    (testing "run 2 is all cache hits, asserted by parsing the log, not internal state"
      (is (= (count parsed-exp) (count parsed2)))
      (is (= (mapv :key parsed-exp) (mapv :key parsed2)))
      (is (= (mapv :label parsed-exp) (mapv :label parsed2)))
      (is (every? (fn [e] (= :hit (:outcome e))) parsed2))
      (is (every? (fn [e] (or (= 1 (:tier e)) (= 2 (:tier e)))) parsed2))
      (is (not (some (fn [e] (= 'mini.unused (:label e))) parsed2)))
      (is (not (some (fn [e] (= :built (:outcome e))) parsed2))))
    (testing "a different told leaf digest re-keys mini.core and mini.app (own digest is in :inputs)"
      (let [s (load-script)
            step (assoc (first (:steps s)) :digests {'mini.core "core-2-synthetic" 'mini.app "app-1-synthetic"})
            s2 (assoc s :steps [step])
            g0 (assoc (graph-from-script s2) :cas (cas/disk-tier (str cas-root "-d2")))
            g2 (reduce (fn [g st] (apply-step g s2 st)) g0 (:steps s2))
            k1 (mapv :key (:log1 r))
            k2 (mapv :key (:log g2))]
        (rm-rf! (str cas-root "-d2"))
        (is (= 2 (count k2)))
        (is (not= (nth k1 0) (nth k2 0)))
        (is (not= (nth k1 1) (nth k2 1)))))))
