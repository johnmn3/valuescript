;; Core-census rename lock-ins -- CC-REN-01..13.
;;
;; These 13 builtins were renamed/moved in the VSv1→VSv2 port and resolve in VSv2
;; today. Each deftest locks in the current location/spelling so the rename cannot
;; regress. Qualification caveat (verified 2026-10-11 on j.slaa.us): only `in-ns`,
;; `with-out-str` and `nat-int?` resolve as BARE names; the rest require their
;; qualified form (6 of the 13). The tests use the verified-working form and assert
;; the bare old spelling stays dead via `(resolve 'old-name)` → nil.
;;
;; Correction to the plan (CC-REN-02/03/05/06/10/13): the plan suggests
;; `(resolve 'vs.core/async-to-array)` as the positive check, but `resolve` does NOT
;; see qualified names at runtime (verified: returns nil even though the var is
;; directly referenceable). Positives therefore use direct reference (`fn?` on the
;; qualified symbol); `resolve` is used only for the bare-name negatives.
;;
;; Also in this file: Thread/sleep precision (CC-REN-12 extended) and the
;; BigInt<->Long coercion rules the census probed (plan §New findings / §Can't-test-3).
(ns core-census-renames-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.analyzer :as an]
            [vs.cljs :as cljs]
            [vs.region :as mmap]
            [vs.thread :as th]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(defn- trip?
  "did thunk end in a trip -- a call the runtime does not implement, which no catch
   takes (vs/docs/abi.md)? Mirrors test/vs/core_fn_arity_test.vs."
  [thunk]
  (vs.core/rt-trip? (vs.core/rt-try-any thunk)))

;; ── CC-REN-01 -- `in-ns` is a kernel primitive ─────────────────────────────
;; `in-ns` is a COMPILE-TIME namespace switch (vs/src/vs/kernel/wasm/compile.vs,
;; `compile_resolve_symbol`): (in-ns 'NAME) redirects the compilation of every form
;; after it into NAME and evaluates to the namespace object
;; (#object[clojure.lang.Namespace ... "user"]). It does NOT rebind the runtime `*ns*`
;; var -- (ns-name *ns*) keeps reading the old namespace afterwards (verified
;; 2026-10-11: a deftest asserting (= 'user (ns-name *ns*)) after (in-ns 'user) FAILS).
;; The sequence below runs at the top level: the two defs land in `user`, then the
;; compiler is switched back so the rest of this file compiles into the test ns.

(in-ns 'user)
(def cc-ren-01-ns-object (in-ns 'user)) ; evaluates to the user namespace object
(def cc-ren-01-marker :in-user)          ; lands in the user namespace
(in-ns 'core-census-renames-test)        ; switch the compiler back

(deftest cc-ren-01-in-ns
  (testing "in-ns compiles, runs, and evaluates to the user namespace object"
    (is (re-find #"clojure.lang.Namespace.*user" (pr-str user/cc-ren-01-ns-object))
        "the object prints as the user namespace"))
  (testing "the switch takes effect: a def compiled after (in-ns 'user) lands in user"
    (is (= :in-user @#'user/cc-ren-01-marker))
    (is (nil? (resolve 'cc-ren-01-marker))
        "the marker is NOT in the test namespace"))
  (testing "switching back works: later defs land in the test ns again"
    (is (some? (resolve 'cc-ren-01-in-ns))
        "this deftest's own def is in core-census-renames-test")))

;; ── CC-REN-02 -- `async-to-vec` → `vs.core/async-to-array` (qualified only) ──

(deftest cc-ren-02-async-to-array
  (testing "the qualified name resolves to a fn"
    (is (fn? vs.core/async-to-array)))
  (testing "the old bare name stays dead"
    (is (nil? (resolve 'async-to-vec))
        "verified: `X 2 0 2689 Unable to resolve symbol: async-to-vec in this context`")))

;; ── CC-REN-03 -- `slab-census` → `vs.core/get-slab-census` ──────────────────
;; Retargeted for L03 (the L03 plan C30): this deftest pinned the call as the
;; platform-only trip ("served by the host js/V export; ^:platform-only"). C30 is the contract now: "`(get-slab-census)`
;; resolves in a program and answers 16 rows `[{:cls :blockSize :totalBlocks :freeBlocks :usedBlocks :pages} …]`
;; consistent with `(js/kr.alloc_class_audit)`" -- core.vs get-slab-census "loses `^:platform-only`" (L03 ports,
;; 7090b7597). The full contract is test/xfail/allocator/alloc_census_api_test.vs; this file keeps the rename lock-in.

(deftest cc-ren-03-get-slab-census
  (testing "the qualified name resolves to a fn"
    (is (fn? vs.core/get-slab-census)))
  (testing "calling it answers the 16 VSv1 census rows (L03 C30), not a trip"
    (is (not (trip? (fn [] (vs.core/get-slab-census)))))
    (let [c (vs.core/get-slab-census)]
      (is (= 16 (count c)))
      (is (= #{:cls :blockSize :totalBlocks :freeBlocks :usedBlocks :pages} (set (keys (first c)))))
      (is (every? #(= (:totalBlocks %) (+ (:usedBlocks %) (:freeBlocks %))) c))))
  (testing "the old bare name stays dead"
    (is (nil? (resolve 'slab-census)))))

;; ── CC-REN-04 -- `js-obj` → `vs-js-obj`: bare `js-obj` still works ───────────
;; (the qualified form's infinite recursion is CC-COR-VSJSOBJ, tested separately)

(deftest cc-ren-04-js-obj
  (testing "bare (js-obj :a 1) returns {:a 1}"
    (is (= {:a 1} (js-obj :a 1)))
    (is (= {} (js-obj))))
  (testing "the census's 'compiler-internal TRIP! rows only' claim is wrong for user code"
    (is (map? (js-obj :a 1 :b 2)))))

;; ── CC-REN-05/06 -- `start/stop-alloc-tracking` ─────────────────────────────
;; Retargeted for L03 (the L03 plan C28, C31): these deftests pinned both names as
;; qualified-only platform stubs that trip. C31 is the contract now: "`(start-alloc-tracking)` and
;; `(stop-alloc-tracking)` resolve in a program; `start` answers nil, `stop` answers C28's rows", C28 being "arms
;; per-class alloc/free counters for this instance and `stop-alloc-tracking` answers them as `[{:cls c :blockSize b
;; :allocs a :frees f :leaked (- a f)} …]` for the 16 classes, then disarms" (core.vs start/stop-alloc-tracking over
;; rt-alloc-track-start/stop, L03 ports 7090b7597). So the bare names resolve (the "stays dead" half is withdrawn
;; for these two names only) and the calls answer. The counting contract is test/xfail/allocator/alloc_stats_test.vs.

(deftest cc-ren-05-start-alloc-tracking
  (testing "the qualified name resolves to a fn"
    (is (fn? vs.core/start-alloc-tracking)))
  (testing "calling it arms the counters and answers nil (L03 C31), not a trip"
    (is (not (trip? (fn [] (vs.core/start-alloc-tracking)))))
    (is (nil? (vs.core/start-alloc-tracking)))
    (vs.core/stop-alloc-tracking))
  (testing "the bare name resolves too (L03 C31: it resolves in a program)"
    (is (some? (resolve 'start-alloc-tracking)))))

(deftest cc-ren-06-stop-alloc-tracking
  (testing "the qualified name resolves to a fn"
    (is (fn? vs.core/stop-alloc-tracking)))
  (testing "calling it answers C28's 16 rows and disarms (L03 C28/C31), not a trip"
    (vs.core/start-alloc-tracking)
    (let [st (vs.core/stop-alloc-tracking)]
      (is (vector? st))
      (is (= 16 (count st)))
      (is (= #{:cls :blockSize :allocs :frees :leaked} (set (keys (first st)))))
      (is (every? #(= (:leaked %) (- (:allocs %) (:frees %))) st)))
    (let [again (vs.core/stop-alloc-tracking)]
      (is (every? #(= 0 (:allocs %) (:frees %) (:leaked %)) again) "a stop while disarmed answers all-zero rows")))
  (testing "the bare name resolves too (L03 C31)"
    (is (some? (resolve 'stop-alloc-tracking)))))

;; ── CC-REN-07 -- `with-out-str` macro present and working ────────────────────

(deftest cc-ren-07-with-out-str
  (testing "captures stdout"
    (is (= "hi\n" (with-out-str (println "hi")))))
  (testing "nested with-out-str composes (inner capture is discarded by inner)"
    (is (= "outer\n" (with-out-str
                       (with-out-str (println "inner"))
                       (println "outer")))))
  (testing "empty body → empty string"
    (is (= "" (with-out-str)))))

;; ── CC-REN-08/09 -- `wasm-memory-read/write-f32` ──────────────────────────────
;; The compiler maps :f32 fields to the two names. The user-callable rows are L09 C8's (VSv1's
;; _wasmMemoryReadF32 / _wasmMemoryWriteF32, 1b37d45e:src/vs/runtime.js:2556, :2583): their contract --
;; the names resolve and round-trip a binary32 -- is test/xfail/core-census/mem_ops_test.vs
;; (mem-f32-roundtrip, mem-wide-ops-are-functions), which moves here when green. The two "bare name does NOT
;; resolve (documented gap)" assertions this file carried pinned the gap itself (master plan section 2 rule 5)
;; and are carried by those deftests, inverted to the contract.

(deftest cc-ren-08-read-f32-intrinsic
  (testing "the compiler maps :f32 fields to the read intrinsic"
    (is (= "wasm-memory-read-f32" (an/vs-prim-read-fn "f32")))))

(deftest cc-ren-09-write-f32-intrinsic
  (testing "the compiler maps :f32 fields to the write intrinsic"
    (is (= "wasm-memory-write-f32" (an/vs-prim-write-fn "f32")))))

;; ── CC-REN-10 -- `file-mmap` → `vs.mmap/map-file!` (re-shaped) ───────────────

(deftest cc-ren-10-map-file!
  (testing "the qualified name resolves to a fn"
    (is (fn? mmap/map-file!)))
  (testing "on the hostless leg the call throws the embedder-missing error (catchable)"
    (let [e (caught (fn [] (mmap/map-file! "/tmp/cc-ren-10-probe" 65536)))]
      (is (not= :returned e) "it threw")
      (is (re-find #"no embedder serves the doorbell" (str (ex-message e)))
          "message names the missing vs-eve-host embedder")))
  (testing "the old bare name stays dead"
    (is (nil? (resolve 'file-mmap))
        "verified: `X 2 0 2689 Unable to resolve symbol: file-mmap in this context`")))
;; NOTE: the return shape {:addr ... :len 65536 :path ... :size ...} and the new arity
;;   [path window-bytes opts] can only be asserted under vs-eve-host (vs/hosts/eve-mmap),
;;   which serves the doorbell. This file locks in the hostless-leg behavior.

;; ── CC-REN-11 -- `nat-int?` keeps its spelling ───────────────────────────────

(deftest cc-ren-11-nat-int?
  (testing "bare nat-int? works"
    (is (true? (nat-int? 5)))
    (is (false? (nat-int? -1)))
    (is (false? (nat-int? 1.5))))
  (testing "bare num-nat-int? does NOT resolve -- the user-visible name is unchanged"
    (is (nil? (resolve 'num-nat-int?))
        "only the impl moved (vs.core/num-nat-int?, vs/src/vs/analyzer.vs:6815)")))

;; ── CC-REN-12 -- `Thread/sleep` is a java-arm (+ precision) ──────────────────

(deftest cc-ren-12-thread-sleep
  (testing "Thread/sleep works via Java interop and a marker prints after it"
    (let [t0 (System/nanoTime)]
      (Thread/sleep 10)
      (let [ms (/ (- (System/nanoTime) t0) 1000000.0)]
        (is (>= ms 10) "slept at least the requested 10ms")
        (is (< ms 5000) "did not hang (coarse bound -- shared box)")))))

(deftest cc-ren-12-sleep-precision
  (testing "sleep precision: elapsed >= requested at 10/50/100ms (overshoot reported)"
    (doseq [ask [10 50 100]]
      (let [t0 (System/nanoTime)
            _ (Thread/sleep ask)
            ms (/ (- (System/nanoTime) t0) 1000000.0)]
        (println (str "  Thread/sleep " ask "ms → measured " ms "ms"))
        (is (>= ms ask) (str "sleep " ask "ms was not short"))
        (is (< ms (+ ask 5000)) (str "sleep " ask "ms stayed within the coarse bound"))))))
;; Can't-test-4: sub-10ms precision is not assertable on this shared 4-core box;
;;   the above pins "never short, coarsely bounded" only.

;; ── CC-REN-13 -- `js-delete` → `vs.cljs/delete-prop!` (qualified only) ───────

(deftest cc-ren-13-delete-prop!
  (testing "the qualified form removes a box's key"
    (let [o (cljs/make-box "T" [["a" 1] ["b" 2]])]
      (is (true? (cljs/has-prop? "a" o)))
      (is (true? (cljs/delete-prop! o "a")))
      (is (false? (cljs/has-prop? "a" o)) "the key is gone")
      (is (true? (cljs/has-prop? "b" o)) "siblings untouched")))
  (testing "on a non-box it is a no-op returning true (JS drop-the-write semantics)"
    (is (true? (cljs/delete-prop! {:a 1} "a"))))
  (testing "bare js-delete stays unresolved outside the CLJS-compat analyzer rewrite"
    (is (nil? (resolve 'js-delete))
        "verified: `X 2 0 2689 Unable to resolve symbol: js-delete in this context`; it only materializes via the CLJS path (vs/src/vs/analyzer.vs:7199)")))
;; NOTE: (vs.cljs/delete-prop! ...) without a (:require [vs.cljs ...]) compiles but
;;   trips at runtime (RUN-TRIP form 0 vs.cljs/delete-prop!) -- the ns must be required.

;; ── BigInt<->Long coercion rules (plan §New findings; numerics-strings owns the ──
;; ── full tower -- this file pins the observed core-census surface) ───────────

(deftest bigint-long-coercion-rules
  (testing "literals: i64-range reads as Long, beyond reads as BigInt"
    (is (= "java.lang.Long" (:name (type 42))))
    (is (= "clojure.lang.BigInt" (:name (type 42N))))
    (is (= "clojure.lang.BigInt" (:name (type 18446744073709551615))))
    (is (= 18446744073709551615N 18446744073709551615) "u64-max literal, N-suffixed print"))
  (testing "cross-type numeric equality holds"
    (is (= 42 42N))
    (is (= 18446744073709551615N 18446744073709551615)))
  (testing "mixed arithmetic promotes to BigInt (no silent Long wrap)"
    (is (= 50N (+ 42N 8)))
    (is (= 9223372036854775808N (+ 9223372036854775807N 1)) "BigInt + does not overflow")
    (is (= -1N (- 0N 1)))
    (is (= 3N (quot 7N 2))))
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): the sum
  ;; wraps, the wasm instruction's answer, and never promotes; under --long-overflow throw it throws "long overflow".
  ;; Before: ArithmeticException "integer overflow" in every program
  (testing "Long arithmetic wraps on overflow (it never promotes), or throws under --long-overflow throw"
    (is (= (if (= :throw (vs.core/long-overflow-mode)) "long overflow" -9223372036854775808)
           (try (+ 9223372036854775807 1) (catch ArithmeticException e (ex-message e))))))
  (testing "explicit coercions"
    (is (= 42N (bigint 42)))
    (is (= 42 (long 42N)))
    (is (= 4N (bigint 4.5)) "double → BigInt truncates")
    (let [e (caught (fn [] (long 9223372036854775808N)))]
      (is (not= :returned e) "out-of-range BigInt → Long throws")
      (is (re-find #"out of range for long" (str (ex-message e)))))))
