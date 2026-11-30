;; vs-test-timeout: 180
(ns lpy-grant-test
  "W4-B spawn grant (John's ruling 2026-11-29 6:24 PM ET): the runtime ceiling
   is mapped, not narrowed; the :lpy grant is the 5-name budget, enforced at
   instantiation. Never weakens the Layer-1 tagger or the existing lpy proof
   tests. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.lpy-grant :as g]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.wasm :as wasm]))

(defn- thrown
  "[:returned] when f returns, else [:thrown class message]"
  [f]
  (try (do (f) [:returned]) (catch Exception e [:thrown (:vs-type e) (ex-message e)])))

(def ceiling-path "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling.edn")
(def venue-map-path "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling-9a78637e.edn")
(def grant-path "docs/bazel-lanes/w4-basilisp/spawn-grant.edn")
(def imports-wasm-path "test-fixtures/lpy-grant/python-imports.wasm")
(def call-sock-path "test-fixtures/lpy-grant/call-sock-accept.wasm")
(def startup-log-path "docs/bazel-lanes/w4-basilisp/evidence/grant/strict-5-grant-startup.log")
(def sock-log-path "docs/bazel-lanes/w4-basilisp/evidence/grant/call-sock-accept-trap.log")
(def control-digests-path "docs/bazel-lanes/w4-basilisp/evidence/grant/control-digests.txt")
(def allow-env-digests-path "docs/bazel-lanes/w4-basilisp/evidence/grant/allow-env-digests.txt")
(def gate-path "docs/bazel-lanes/w4-basilisp/gate-c.edn")

(deftest reach-map-is-present-and-equals-the-import-trace
  (testing "checked-in ceiling equals prove-module over the 42-import fixture (the import trace)"
    (let [cmap (read-string (slurp ceiling-path))
          b (slurp-bytes imports-wasm-path)]
      (is (= 42 (:import-count cmap)))
      (is (= [] (:unknown cmap)))
      (is (= 14 (count (:proven cmap))))
      (is (= 42 (count (:imports cmap))))
      (is (true? (g/map-equals-imports? cmap b)))
      (is (= g/ceiling-interfaces (:proven cmap)))
      (is (contains? (:proven cmap) "wasi:sockets/tcp"))
      (is (contains? (:proven cmap) "wasi:cli/environment"))
      (is (contains? (:proven cmap) "wasi:filesystem/types")))))

(deftest grant-is-subseteq-budget-and-is-not-widened
  (testing "the official grant equals the 5-name budget; the 9 extras stay denied"
    (let [filed (read-string (slurp grant-path))
          gate (read-string (slurp gate-path))]
      (is (= g/lpy-budget (:budget filed)))
      (is (= g/lpy-budget (:grant filed)))
      (is (true? (g/grant-fits-budget? (:grant filed) (:budget filed))))
      (is (= g/denied-interfaces (:denied-interfaces filed)))
      (is (= 9 (count (:denied-interfaces filed))))
      (is (= 5 (count (:grant filed))))
      (is (= (:inferred gate) (:grant filed)))
      (is (not (contains? (:grant filed) "wasi:cli/environment")))
      (is (not (contains? (:grant filed) "wasi:random/random")))
      (is (not (contains? (:grant filed) "wasi:sockets/tcp"))))))

(deftest check-world-accepts-the-official-grant
  (testing "check-world! answers Roots with env/random/stdio/network/exit nil"
    (let [cmap (read-string (slurp ceiling-path))
          roots (g/check-world! {:map cmap :grant g/spawn-grant :budget g/lpy-budget})]
      (is (true? (:preopens roots)))
      (is (true? (:wall-clock roots)))
      (is (true? (:mono-clock roots)))
      (is (nil? (:env roots)))
      (is (nil? (:secure-random roots)))
      (is (nil? (:exit roots)))
      (is (nil? (:stdin roots)))
      (is (nil? (:stdout roots)))
      (is (nil? (:stderr roots)))
      (is (nil? (:network roots)))
      (is (= 5 (count (g/effective-reach (:proven cmap) g/spawn-grant)))))))

(deftest check-world-fails-a-runtime-with-no-map
  (testing "gates fail any runtime with no capability map on file"
    (is (= :thrown (first (thrown (fn [] (g/check-world! {:map nil :grant g/spawn-grant :budget g/lpy-budget}))))))
    (is (= :thrown (first (thrown (fn [] (g/check-world! {:map {:proven nil :import-count 0} :grant g/spawn-grant :budget g/lpy-budget}))))))
    (let [venue (read-string (slurp venue-map-path))]
      (is (nil? (:proven venue)))
      (is (false? (:blob-on-box venue)))
      (is (= :thrown (first (thrown (fn [] (g/check-world! {:map venue :grant g/spawn-grant :budget g/lpy-budget})))))))))

(deftest check-world-refuses-a-widened-grant
  (testing "adding sockets to the grant is not ⊆ the budget and is refused"
    (let [cmap (read-string (slurp ceiling-path))
          wide (conj g/spawn-grant "wasi:sockets/tcp")]
      (is (false? (g/grant-fits-budget? wide g/lpy-budget)))
      (is (= :thrown (first (thrown (fn [] (g/check-world! {:map cmap :grant wide :budget g/lpy-budget})))))))))

(deftest denied-preview1-names-are-ungranted-only
  (testing "the 11 ungranted-only preview1 names are trapped; mixed fd_write/fd_read/poll_oneoff are not"
    (let [deny (g/denied-names g/spawn-grant)]
      (is (contains? deny "environ_sizes_get"))
      (is (contains? deny "args_get"))
      (is (contains? deny "proc_exit"))
      (is (contains? deny "random_get"))
      (is (contains? deny "sock_accept"))
      (is (contains? deny "sched_yield"))
      (is (contains? deny "sock_recv_from"))
      (is (contains? deny "sock_send_to"))
      ;; 13 names in preview1-caps; this python.wasm has 11 of them (no sock_recv_from / sock_send_to)
      (is (= 13 (count deny)))
      (is (not (contains? deny "fd_write")))
      (is (not (contains? deny "fd_read")))
      (is (not (contains? deny "poll_oneoff")))
      (is (not (contains? deny "clock_time_get")))
      (is (not (contains? deny "fd_prestat_get"))))))

(deftest grant-patch-renames-only-denied-imports
  (testing "python-imports.wasm under the grant keeps mixed/granted names on preview1"
    (let [b (slurp-bytes imports-wasm-path)
          deny (g/denied-names g/spawn-grant)
          patched (g/apply-grant-patches b deny)
          before (g/import-spans b)
          after (g/import-spans patched)]
      (is (= 42 (count before)))
      (is (= 42 (count after)))
      (is (= 11 (count (g/patch-offsets before deny))))
      (is (every? (fn [s] (= g/preview1-module (:module s))) before))
      (is (= 11 (count (filter (fn [s] (= g/denied-module (:module s))) after))))
      (is (= 31 (count (filter (fn [s] (= g/preview1-module (:module s))) after))))
      (is (some (fn [s] (and (= "fd_write" (:name s)) (= g/preview1-module (:module s)))) after))
      (is (some (fn [s] (and (= "sock_accept" (:name s)) (= g/denied-module (:module s)))) after))
      (is (some (fn [s] (and (= "environ_sizes_get" (:name s)) (= g/denied-module (:module s)))) after)))))

(deftest stubs-export-unreachable-denied-functions
  (testing "stub-wasm exports every denied name with an unreachable body"
    (let [b (slurp-bytes imports-wasm-path)
          deny (g/denied-names g/spawn-grant)
          funcs (g/stub-funcs-from-module b deny)
          stubs (g/stub-wasm funcs)
          m (wasm/parse stubs)
          names (set (map (fn [f] (nth f 0)) funcs))]
      (is (= 11 (count funcs)))
      (is (contains? names "sock_accept"))
      (is (contains? names "environ_sizes_get"))
      (is (= 0 (:nimp m)))
      (is (= 11 (:ndef m)))
      ;; each body is locals 0, unreachable, end — 3 bytes past the size field
      (doseq [f (range 11)]
        (let [s (:bytes m)
              bs (wasm/body-start m f)
              be (wasm/body-end m f)]
          (is (= 3 (- be bs)))
          (is (= 0 (.charCodeAt s bs)))
          (is (= 0 (.charCodeAt s (+ bs 1))))
          (is (= 11 (.charCodeAt s (+ bs 2)))))))))

(deftest out-of-grant-call-is-a-hard-error
  (testing "call-sock-accept under the grant is patched to the denied module; the recorded run traps"
    (let [b (slurp-bytes call-sock-path)
          deny (g/denied-names g/spawn-grant)
          patched (g/apply-grant-patches b deny)
          after (g/import-spans patched)
          log (slurp sock-log-path)]
      (is (= 1 (count after)))
      (is (= "sock_accept" (:name (first after))))
      (is (= g/denied-module (:module (first after))))
      (is (not= -1 (.indexOf log "unreachable")))
      (is (not= -1 (.indexOf log "wasm trap"))))))

(deftest official-grant-traps-cpython-at-environ-sizes-get
  (testing "the 5-name grant is not widened; CPython startup needs cli/environment and traps"
    (let [log (slurp startup-log-path)
          filed (read-string (slurp grant-path))]
      (is (not= -1 (.indexOf log "environ_sizes_get")))
      (is (not= -1 (.indexOf log "__wasilibc_initialize_environ")))
      (is (not= -1 (.indexOf log "_start")))
      (is (not= -1 (.indexOf log "unreachable")))
      (is (= "wasi:cli/environment" (get-in filed [:startup-blocked :capability])))
      (is (not (contains? (:grant filed) "wasi:cli/environment"))))))

(deftest diagnostic-allow-env-digests-matched-the-unpatched-control
  (testing "a diagnostic grant that also allowed cli/environment (NOT the official grant) produced the same compile digests as the unpatched control of the same invocation"
    (is (= (slurp control-digests-path) (slurp allow-env-digests-path)))
    (let [t (slurp control-digests-path)]
      (is (not= -1 (.indexOf t "UNIT d6841b47f0e768b59aeba824918c86abea84fed988392358cd7045c80584b830"))))))
