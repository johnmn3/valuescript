(ns build-drift-test
  "W4-D (drift + budgets; Bazel build-out IMPL-PLAN §3.6, §4.1 negative gates): the drift rule
   (vs.toolchain.build-proof/check-drift!, package-leg!) and the two D2 budget shapes
   (vs.toolchain.build-model/check-analysis-budgets! for libraries, lock-caps-problems for programs),
   each asserted as its expected ex-info / failure shape.
   The module is the tree's own WASI program fixture hello.wasm; the DOCTORED module is hello.wasm with
   one extra import spliced into its import section (wasi:http/outgoing-handler@0.2.0 · handle), so its
   proven set exceeds the inferred set by exactly one capability. Inferred / budget / lock sets are
   hand-stated in the §3.6 shape {label {sister #{…}}} — no Layer-1 tagger output is in the base."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]))

(b/init-bytes!)

(defn- fixture [f]
  (try (slurp (str "vs/toolchain/fixtures/" f))
       (catch Exception e (slurp (str "toolchain/fixtures/" f)))))

(defn- u-str [v] (b/bytes-of-ints v))

(defn- splice-import
  "the module s with one more func import appended to its import section (the build_proof suite's splice)"
  [s module name]
  (let [m (wasm/parse s)
        sec (first (filter (fn [x] (= 2 (first x))) (:sections m)))
        cstart (nth sec 1) cend (nth sec 2) hdr (nth sec 3)
        cnt (wasm/uleb s cstart)
        entry (b/join-bytes [(b/byte-str (count module)) module (b/byte-str (count name)) name
                             (b/byte-str 0) (b/byte-str 0)])
        content (b/join-bytes [(u-str (wasm/enc-u (+ cnt 1))) (subs s (wasm/leb-end s cstart) cend) entry])]
    (b/join-bytes [(subs s 0 hdr) (b/byte-str 2) (u-str (wasm/enc-u (count content))) content
                   (subs s cend)])))

(def hello-proven
  #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stdin" "wasi:cli/stdout"
    "wasi:cli/stderr" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock"
    "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams"})

(defn- thrown [f] (try (f) nil (catch Exception e e)))

(deftest drift-holds-and-reports-headroom
  (let [p (proof/prove-module (fixture "hello.wasm"))]
    (testing "proven ⊆ inferred: no violation; the inferred names nothing proved are headroom"
      (let [d (proof/check-drift! "//fx:hello" :vs p (conj hello-proven "wasi:random/random"))]
        (is (= [] (:violations d)))
        (is (= ["wasi:random/random"] (:headroom d)))))
    (testing "inferred = proven exactly: no headroom"
      (is (= [] (:headroom (proof/drift p hello-proven)))))))

(deftest doctored-module-fails-the-build
  (let [doctored (splice-import (fixture "hello.wasm") "wasi:http/outgoing-handler@0.2.0" "handle")
        p (proof/prove-module doctored)]
    (testing "the doctored module proves exactly one capability beyond hello's"
      (is (= (conj hello-proven "wasi:http/outgoing-handler") (:proven p))))
    (testing "check-drift! fails naming the capability and the import that proved it"
      (let [e (thrown (fn [] (proof/check-drift! "//fx:hello" :vs p hello-proven)))
            d (ex-data e)]
        (is (some? e))
        (is (= :build-proof/drift (:type d)))
        (is (= "wasi:http/outgoing-handler" (:capability d)))
        (is (= "wasi:http/outgoing-handler@0.2.0/handle" (:import d)))
        (is (str/includes? (ex-message e) "wasi:http/outgoing-handler (import wasi:http/outgoing-handler@0.2.0/handle)"))))
    (testing "the packaging step refuses the doctored module the same way"
      (let [e (thrown (fn [] (proof/package-leg! {:label "//fx:hello" :leg :vs :bytes doctored
                                                   :inferred hello-proven})))]
        (is (= :build-proof/drift (:type (ex-data e))))
        (is (= "wasi:http/outgoing-handler" (:capability (ex-data e))))))
    (testing "the un-doctored module packages: the proven set is what ships"
      (let [r (proof/package-leg! {:label "//fx:hello" :leg :vs :bytes (fixture "hello.wasm")
                                   :inferred hello-proven})]
        (is (= hello-proven (:proven r)))
        (is (= [] (:headroom r)))))))

(def lib-config
  {:bazel/version 1 :module {:name "fx" :version "0.0.1"}
   :sisters {:vs {:runtime :wasmtime}}
   :targets [{:label "//fx:lib" :caps {:vs #{"wasi:cli/stdout" "wasi:cli/stderr"}}}
             {:label "//fx:prog" :kind :program :caps {:vs #{"wasi:cli/stdout"}}}]})

(deftest library-over-budget-is-a-compile-error
  (testing "the config validates (:kind is a known shape)"
    (is (= lib-config (model/validate lib-config))))
  (testing "D2 library shape: inferred past budget hard-errors at ANALYSIS, naming the capability"
    (let [e (thrown (fn [] (model/check-analysis-budgets!
                            lib-config {"//fx:lib" {:vs #{"wasi:cli/stdout" "wasi:sockets/tcp"}}})))
          d (ex-data e)]
      (is (= :build-model/over-budget (:type d)))
      (is (= :analysis (:phase d)))
      (is (= "wasi:sockets/tcp" (:capability d)))
      (is (str/includes? (ex-message e) "compile error: library //fx:lib leg :vs infers wasi:sockets/tcp"))))
  (testing "within budget: passes"
    (is (some? (model/check-analysis-budgets! lib-config {"//fx:lib" {:vs #{"wasi:cli/stdout"}}}))))
  (testing "Layer-2 re-check at packaging: a proven set past a library budget fails there too"
    (let [e (thrown (fn [] (proof/package-leg! {:label "//fx:lib" :leg :vs :bytes (fixture "hello.wasm")
                                                 :inferred hello-proven
                                                 :budget #{"wasi:cli/stdout" "wasi:cli/stderr"}})))
          d (ex-data e)]
      (is (= :build-proof/over-budget (:type d)))
      (is (= :proof (:phase d)))
      (is (= "wasi:cli/environment" (:capability d)))
      (is (= "wasi_snapshot_preview1/args_sizes_get" (:import d))))))

(deftest program-over-budget-is-a-lockfile-gate
  (let [widened {"//fx:prog" {:vs #{"wasi:cli/stdout" "wasi:sockets/tcp"}}}]
    (testing "D2 program shape: NOT a compile error at analysis"
      (is (= widened (model/check-analysis-budgets! lib-config widened))))
    (testing "not a packaging error either: the program packages and its proven set ships"
      (is (= hello-proven
             (:proven (proof/package-leg! {:label "//fx:prog" :leg :vs :bytes (fixture "hello.wasm")
                                           :inferred hello-proven :budget #{"wasi:cli/stdout"}
                                           :kind :program})))))
    (testing "the lockfile gate fails, naming the capability past the program's budget"
      (is (= [{:label "//fx:prog" :leg :vs :capability "wasi:sockets/tcp" :problem :program-over-budget}]
             (model/lock-caps-problems lib-config widened))))
    (testing "a program within budget passes the gate; a library's lock set is not this gate's"
      (is (= [] (model/lock-caps-problems lib-config {"//fx:prog" {:vs #{"wasi:cli/stdout"}}
                                                      "//fx:lib" {:vs #{"wasi:cli/stdout"}}}))))
    (testing "an unknown name in a lock :caps is a problem whatever the kind"
      (is (= :unknown-capability
             (:problem (first (model/lock-caps-problems lib-config {"//fx:lib" {:vs #{"acme:track"}}}))))))
    (testing "caps-diff names the widening"
      (is (= {:added [{:label "//fx:prog" :leg :vs :capability "wasi:sockets/tcp"}] :removed []}
             (model/caps-diff {"//fx:prog" {:vs #{"wasi:cli/stdout"}}} widened))))))

(deftest lock-caps-round-trip
  (let [manifest {"//fx:lib" {:vs {:proven #{"wasi:cli/stdout"} :headroom #{"wasi:cli/stderr"}}}}
        lock (model/lock-with-caps {:caps {} :generated-digest "00" :resolved {} :targets {}} manifest)
        text (model/lock->text lock)]
    (testing "the proven set enters :caps; headroom enters the lock census"
      (is (= {"//fx:lib" {:vs #{"wasi:cli/stdout"}}} (:caps lock)))
      (is (= {:vs #{"wasi:cli/stderr"}} (get-in lock [:targets "//fx:lib" :headroom]))))
    (testing "write -> read -> write is byte-identical, and the lock agrees with its manifest"
      (is (= text (model/lock->text (model/read-lock text))))
      (is (= [] (model/lock-manifest-problems (model/read-lock text) manifest))))
    (testing "a lock whose :caps disagrees with the manifest is named"
      (is (= :caps-mismatch
             (:problem (first (model/lock-manifest-problems
                               (assoc lock :caps {"//fx:lib" {:vs #{"wasi:cli/stderr"}}}) manifest))))))))

(deftest bad-kind-is-a-schema-error
  (is (= :build-model/bad-kind
         (try (model/validate (assoc lib-config :targets [{:label "//fx:x" :kind :binary}])) nil
              (catch Exception e (:type (ex-data e)))))))

;; ── the checked-in negative fixtures themselves (test/fixtures/caps-drift/, §4.1) ──────────────────

(defn- tf [rel]
  (try (slurp (str "test/fixtures/caps-drift/" rel))
       (catch Exception e (slurp (str "../test/fixtures/caps-drift/" rel)))))

(deftest checked-in-fixture-shapes
  (testing "(a) doctored-build: the packaging step fails naming the capability and its import"
    (let [inferred (read-string (tf "doctored-build/caps.inferred.edn"))
          e (thrown (fn [] (proof/package-leg! {:label "//fx:doctored" :leg :vs
                                                 :bytes (tf "doctored-build/doctored.wasm")
                                                 :inferred (get-in inferred ["//fx:doctored" :vs])})))]
      (is (= :build-proof/drift (:type (ex-data e))))
      (is (= "wasi:http/outgoing-handler" (:capability (ex-data e))))
      (is (= "wasi:http/outgoing-handler@0.2.0/handle" (:import (ex-data e))))))
  (testing "(b1) budget-lib: a hard compile error at analysis, naming the capability"
    (let [config (model/read-config (tf "budget-lib/bazel.vs.edn"))
          e (thrown (fn [] (model/check-analysis-budgets! config (read-string (tf "budget-lib/caps.inferred.edn")))))]
      (is (= :build-model/over-budget (:type (ex-data e))))
      (is (= :analysis (:phase (ex-data e))))
      (is (= "wasi:sockets/tcp" (:capability (ex-data e))))))
  (testing "(b2/c) program-lock: not a compile error; the committed lock fails the lockfile gate naming the capability"
    (let [config (model/read-config (tf "program-lock/bazel.vs.edn"))
          inferred (read-string (tf "program-lock/caps.inferred.edn"))]
      (is (= inferred (model/check-analysis-budgets! config inferred)))
      (is (= ["D2 program gate: //fx:prog leg :vs :caps widens past its declared budget with wasi:sockets/tcp"]
             (filterv (fn [p] (str/starts-with? p "D2"))
                      (model/verify-lock {:lock-text (tf "program-lock/bazel.lock.edn")
                                          :config-text (tf "program-lock/bazel.vs.edn")
                                          :manifest-text (tf "program-lock/caps.proof.edn")
                                          :module-digests {}})))))))

;; ── plan conformance (wasi-capability-mapping IMPL-PLAN §4.4, toby/bazel-plan @ bd9325cd0a) ─────────

(deftest library-without-budget-is-a-compile-error
  (let [config {:bazel/version 1 :module {:name "fx" :version "0.0.1"}
                :targets [{:label "//fx:bare"}
                          {:label "//fx:partial" :caps {:vs #{"wasi:cli/stdout"}}}
                          {:label "//fx:bareprog" :rule :glojure_program}]}]
    (testing "§4.4: a library with capability-tagged code and no budget at all errors at analysis"
      (let [e (thrown (fn [] (model/check-analysis-budgets! config {"//fx:bare" {:vs #{"wasi:cli/stdout"}}})))]
        (is (= :build-model/no-budget (:type (ex-data e))))
        (is (= :analysis (:phase (ex-data e))))
        (is (= "wasi:cli/stdout" (:capability (ex-data e))))))
    (testing "a per-sister budget map with the leg absent declares no budget for that leg"
      (is (= :build-model/no-budget
             (:type (ex-data (thrown (fn [] (model/check-analysis-budgets!
                                             config {"//fx:partial" {:lpy #{"wasi:clocks/wall-clock"}}}))))))))
    (testing "a library with an empty inferred set needs no budget"
      (is (some? (model/check-analysis-budgets! config {"//fx:bare" {:vs #{}}}))))
    (testing "a *_program rule is program mode: no analysis error without a budget"
      (is (= :program (model/target-kind config "//fx:bareprog")))
      (is (some? (model/check-analysis-budgets! config {"//fx:bareprog" {:glojure #{"wasi:sockets/tcp"}}}))))
    (testing "default kind is :library"
      (is (= :library (model/target-kind config "//fx:bare"))))))

;; ── shared-runtime legs (John's ruling 2026-11-29 6:04 PM ET, option (ii): "Require the runtime's full reach to fit
;;    the budget."): proven = the runtime's full import reach; the observed set is information only ──────────────

(def mini-paths-inferred
  "W4-B's Layer-1 set for //:mini_paths (claude/bazel-w4-basilisp @ 733f486577)"
  #{"wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams" "wasi:clocks/wall-clock"
    "wasi:clocks/monotonic-clock"})

(def mini-paths-observed #{"wasi:filesystem/types" "wasi:io/streams" "wasi:clocks/wall-clock"})

(deftest shared-runtime-leg-is-proven-on-the-runtimes-full-reach
  (let [rt (fixture "hello.wasm")]
    (testing "a runtime whose full reach fits inferred packages; proven = the reach, observed recorded only"
      (let [r (proof/package-unit-leg! {:label "//:u" :leg :lpy :runtime-bytes rt :runtime-digest "d"
                                        :observed #{"wasi:io/streams"} :inferred hello-proven :budget hello-proven})]
        (is (= hello-proven (:proven r)))
        (is (= #{"wasi:io/streams"} (:observed r)))
        (is (= [] (:headroom r)))))
    (testing "an observed set inside inferred does NOT pass when the runtime reaches further"
      (let [e (thrown (fn [] (proof/package-unit-leg! {:label "//:u" :leg :lpy :runtime-bytes rt :runtime-digest "d"
                                                        :observed #{"wasi:io/streams"}
                                                        :inferred #{"wasi:io/streams"}})))]
        (is (= :build-proof/drift (:type (ex-data e))))
        (is (true? (:shared-runtime (ex-data e))))
        (is (= (vec (sort (disj hello-proven "wasi:io/streams"))) (:extra (ex-data e))))))))

(deftest mini-paths-fails-on-pythons-full-reach
  (let [rt (tf "shared-runtime/python-imports.wasm")
        e (thrown (fn [] (proof/package-unit-leg! {:label "//:mini_paths" :leg :lpy :runtime-bytes rt
                                                    :runtime-digest "739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00"
                                                    :observed mini-paths-observed :inferred mini-paths-inferred
                                                    :budget mini-paths-inferred})))
        d (ex-data e)]
    (testing "the leg fails the drift rule, not the budget re-check (drift runs first)"
      (is (= :build-proof/drift (:type d)))
      (is (= "//:mini_paths" (:label d)))
      (is (= :lpy (:leg d))))
    (testing "the 9 capabilities python.wasm reaches past W4-B's 5"
      (is (= ["wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout"
              "wasi:io/poll" "wasi:random/random" "wasi:sockets/tcp" "wasi:sockets/udp"]
             (:extra d))))
    (testing "the message names the leg, the extra capabilities with their imports, and the runtime digest"
      (is (str/includes? (ex-message e) "//:mini_paths leg :lpy on shared runtime sha256 739110bcce69adef"))
      (is (str/includes? (ex-message e) "reaches 9 capabilities outside its inferred set"))
      (is (str/includes? (ex-message e) "wasi:sockets/tcp (import wasi_snapshot_preview1/sock_accept"))
      (is (= "wasi:cli/environment" (:capability d)))
      (is (= "wasi_snapshot_preview1/args_get" (:import d)))
      (is (= "739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00" (:runtime-digest d))))))

(deftest lock-verify-refuses-an-observed-set-record
  (let [manifest {"//:mini_paths" {:lpy {:proven mini-paths-observed :proof :observed :runtime "out/lpy/python.wasm"
                                         :digest "739110bc"}}}
        lock (model/lock-with-caps {:caps {} :generated-digest "00" :resolved {} :targets {}} manifest)
        problems (model/verify-lock {:lock-text (model/lock->text lock)
                                     :manifest-text (pr-str manifest)})]
    (is (some (fn [p] (str/includes? p "recorded on its OBSERVED set on shared runtime sha256 739110bc")) problems))))

;; ── cross-runtime enforcement (John 6:24 PM ET, siding with the Coordinator's 6:15 PM ET shape; reconciles his
;;    6:04 PM ET ruling): ceiling = the runtime's full reach; shipped proven = ceiling ∩ the cohost harness's spawn
;;    grant; gate: ceiling ∩ grant ⊆ budget. Unenforced grant -> :unproven (red); grant ⊄ budget -> :over-grant (red) ──

(def ^:private mp-sha "739110bcce69adef1cfb2f8776ca98284848ba58b3a208d21140daaa87dcfa00")

(defn- mp-leg [grant]
  (proof/package-unit-leg! {:label "//:mini_paths" :leg :lpy :runtime-bytes (tf "shared-runtime/python-imports.wasm")
                            :runtime-digest mp-sha :observed mini-paths-observed :inferred mini-paths-inferred
                            :budget mini-paths-inferred :kind :library :provisional true :grant grant}))

(deftest unproven-record-shape
  (let [r (mp-leg nil)]
    (testing "no enforced grant: packaging does not throw; the leg is :unproven; ceiling = full reach (14)"
      (is (= :unproven (:status r)))
      (is (= 14 (count (:ceiling r))))
      (is (= mp-sha (:runtime-sha256 r))))
    (testing "the grant defaults to the declared budget, :enforced false; proven = ceiling ∩ grant"
      (is (= {:caps mini-paths-inferred :enforced false} (:grant r)))
      (is (= mini-paths-inferred (:proven r))))
    (testing ":runtime-excess = the 9 names past the budget, each with the runtime imports that reach it"
      (is (= ["wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdin" "wasi:cli/stdout"
              "wasi:io/poll" "wasi:random/random" "wasi:sockets/tcp" "wasi:sockets/udp"]
             (mapv :capability (:runtime-excess r))))
      (is (= ["wasi_snapshot_preview1/proc_exit"]
             (:imports (first (filter (fn [x] (= "wasi:cli/exit" (:capability x))) (:runtime-excess r)))))))
    (testing "the observed set stays recorded, information only"
      (is (= mini-paths-observed (:observed r))))
    (testing "the UNPROVEN line names the leg, the 9, the runtime digest and the unenforced grant"
      (let [l (proof/unproven-line "//:mini_paths" :lpy (:runtime-sha256 r) (:runtime-excess r) r)]
        (is (str/starts-with? l (str "UNPROVEN //:mini_paths leg :lpy on shared runtime sha256 " mp-sha)))
        (is (str/includes? l "exceeds its budget by 9 capabilities"))
        (is (str/includes? l "not enforced (:enforced false)"))
        (is (str/includes? l "not a passing leg"))))
    (testing "verify-lock reads an :unproven manifest row as a failing problem, even when lock = manifest"
      (let [manifest {"//:mini_paths" {:lpy {:proven (:proven r) :status :unproven :proof :runtime-reach
                                             :runtime-sha256 mp-sha :runtime-excess (:runtime-excess r) :grant (:grant r)}}}
            lock (model/lock-with-caps {:caps {} :generated-digest "00" :resolved {} :targets {}} manifest)
            problems (model/verify-lock {:lock-text (model/lock->text lock) :manifest-text (pr-str manifest)})]
        (is (some (fn [p] (str/starts-with? p "UNPROVEN //:mini_paths leg :lpy")) problems))))))

(deftest enforced-grant-within-budget-is-green
  (let [r (mp-leg {:caps mini-paths-inferred :enforced true :enforcer "cohost-harness"})]
    (testing "a ceiling (14) larger than the budget (5) is not by itself a failure once the grant is enforced"
      (is (= :proven (:status r)))
      (is (= 14 (count (:ceiling r))))
      (is (= mini-paths-inferred (:proven r)))
      (is (= {:caps mini-paths-inferred :enforced true :enforcer "cohost-harness"} (:grant r)))
      (is (= 9 (count (:runtime-excess r))) "the excess stays recorded (ungranted, absent at spawn)"))
    (testing "a narrower enforced grant ships only ceiling ∩ grant"
      (let [g #{"wasi:filesystem/types" "wasi:io/streams"}]
        (is (= g (:proven (mp-leg {:caps g :enforced true}))))))
    (testing "a runtime whose reach fits is :proven without enforcement"
      (is (= :proven (:status (proof/package-unit-leg! {:label "//:u" :leg :lpy :runtime-bytes (fixture "hello.wasm")
                                                        :runtime-digest "d" :observed #{} :inferred hello-proven
                                                        :budget hello-proven :provisional true})))))))

(deftest grant-wider-than-budget-is-red
  (let [r (mp-leg {:caps (conj mini-paths-inferred "wasi:sockets/tcp") :enforced true :enforcer "cohost-harness"})]
    (is (= :over-grant (:status r)))
    (is (= ["wasi:sockets/tcp"] (:grant-excess r)))
    (is (str/starts-with? (proof/unproven-line "//:mini_paths" :lpy mp-sha (:runtime-excess r) r)
                          "OVER-GRANT //:mini_paths leg :lpy"))
    (let [manifest {"//:mini_paths" {:lpy (assoc r :proof :runtime-reach)}}
          lock (model/lock-with-caps {:caps {} :generated-digest "00" :resolved {} :targets {}} manifest)]
      (is (some (fn [p] (str/starts-with? p "OVER-GRANT //:mini_paths"))
                (model/verify-lock {:lock-text (model/lock->text lock) :manifest-text (pr-str manifest)}))))))

;; ── a shared runtime kept out of git carries a :pin; absent or mismatched, the gate names its producer ──────────

(deftest runtime-pin-names-the-producer
  (let [e {:runtime "out/lpy/python.narrowed.wasm"
           :pin {:sha256 "aa68" :input-sha256 "7391" :producer "W4-B lpy-narrow @ 3ce74e7d8d"}}]
    (is (nil? (proof/runtime-pin-problem "//:mini_paths" :lpy e "aa68")))
    (is (nil? (proof/runtime-pin-problem "//:mini_paths" :lpy {:runtime "x.wasm"} nil)))
    (let [m (proof/runtime-pin-problem "//:mini_paths" :lpy e nil)]
      (is (str/starts-with? m "missing runtime out/lpy/python.narrowed.wasm of //:mini_paths leg :lpy"))
      (is (str/includes? m "W4-B lpy-narrow @ 3ce74e7d8d"))
      (is (str/includes? m "from input sha256 7391; expected sha256 aa68")))
    (is (str/includes? (proof/runtime-pin-problem "//:mini_paths" :lpy e "bbbb") "has sha256 bbbb, not its pin aa68"))))

;; ── G3 (docs/release-model-PLAN.md §11.2): a record's modules classify — l is the link's own module ─────────────────

(defn- imports-module
  "a minimal wasm module whose import section holds one func import per [module name] (every name under 100 bytes,
   at most eight imports: the lengths are one byte)"
  [imps]
  (let [ent (fn [[m n]] (b/join-bytes [(b/byte-str (count m)) m (b/byte-str (count n)) n (b/byte-str 0) (b/byte-str 0)]))
        content (b/join-bytes (vec (cons (b/byte-str (count imps)) (map ent imps))))]
    (b/join-bytes [(b/byte-str 0) "asm" (b/byte-str 1) (b/byte-str 0) (b/byte-str 0) (b/byte-str 0)
                   (b/byte-str 2) (b/byte-str (count content)) content])))

(deftest record-module-imports-classify
  (let [abi [["l" "aget"] ["l" "System/getenv"] ["u" "d0"] ["h" "c0"] ["r" "bi"] ["k" "vc"] ["env" "memory"]]
        m (imports-module abi)]
    (testing "the record ABI's own modules (l u h r k env) are the link's: :link, proving nothing"
      (is (= :link (:class (proof/classify-import "l" "aget" 0))))
      (let [p (proof/prove-module m)]
        (is (= (mapv (fn [[mod nm]] (str mod "/" nm)) abi) (mapv (fn [r] (str (:module r) "/" (:name r))) (:imports p))))
        (is (every? (fn [r] (= :link (:class r))) (:imports p)))
        (is (= #{} (:proven p)))
        (is (= [] (:unknown p)))))
    (testing "prove-module! on a record's module answers, where it threw UNKNOWN on every l import"
      (is (= #{} (:proven (proof/prove-module! m)))))
    (testing "a module outside every table is still UNKNOWN, named, beside the ABI's own"
      (let [e (thrown (fn [] (proof/prove-module! (imports-module [["l" "aget"] ["zz" "y"]]))))]
        (is (= ["zz/y"] (:unknown (ex-data e))))))
    (testing "a wasi import beside the ABI's own is proven, not ignored"
      (let [p (proof/prove-module! (imports-module [["l" "aget"] ["wasi_snapshot_preview1" "random_get"]]))]
        (is (= (get proof/preview1-caps "random_get") (:proven p)))
        (is (seq (:proven p)))))))
