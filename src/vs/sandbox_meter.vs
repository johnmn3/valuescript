;; sandbox_meter.vs — L-0 gas / memory / network / storage metering:
;; source of truth (ns vs.sandbox-meter). Port of src/vs/sandbox_meter.js
;; (step-6 unit, 2026-09-01; the JS is deleted in the same change).
;; Delivery: committed cold-boot artifact sandbox_meter_boot_artifact.mjs
;; — regenerate after any edit here:
;;   node scripts/gen-ir-boot-artifact.mjs --target sandbox_meter
;;
;; RUNTIME-FREE BY CONSTRUCTION (the knc posture): pure computation over
;; plain JS objects — field reads, method members, defineProperty
;; getters. No runtime vars, no core collection ops, no host reach
;; beyond js/Date.now and the guarded process.env identity read the JS
;; had. The artifact therefore installs against the generated stub-$
;; with NO seam imports and NO dep-links, so a CF-worker bundle (the
;; cf_entry.js consumer) stays as dependency-free as the deleted JS.
;;
;; SURFACE CONTRACT — the JS classes' duck surface, kept 1:1 so method
;; calls and field reads at every consumer are unchanged:
;;   - factories mkGasMeter/mkMemoryMeter/mkNetworkMeter/mkStorageMeter
;;     return plain objects with the same data fields, the same method
;;     members, and the same DERIVED GETTERS (total, exhausted,
;;     interpreterGas, liveBytes, persistedBytes) the classes carried;
;;   - class identity is replaced by a _vsMeterKind tag + the
;;     isGasMeter/isMemoryMeter/isNetworkMeter/isStorageMeter
;;     predicates. The one instanceof consumer (kernel/meter.js:125)
;;     and the three construction sites (kernel/meter.js:127,
;;     cf_entry.js:46-47, calibration-real-workload.vs:163-164) move
;;     to the factories/predicate in the same change;
;;   - GasExhausted / MemoryExhausted follow the mkValueScriptError
;;     precedent: a js/Error with .name and .meter, thrown from the
;;     same points. Nothing imported the classes (they were not
;;     exported); kernel/meter.js already synthesizes its own by name;
;;   - MeterSnapshot stays a DATA export carrying now/delta fn members
;;     so the `MeterSnapshot.now(...)` call shape survives verbatim;
;;   - emitMeterSnapshot returns a Promise exactly as the JS async fn
;;     did, built as a .then chain (facade targets refuse hasAwait).

(ns vs.sandbox-meter)

;; Forward declarations for the per-form compiler (Clojure semantics: a reference to a
;; var not yet defined and not declared is an error at the form). These names are used
;; before their defs below; the migration census reads zero uncovered forward references.
(declare
  js-fn? -hostObj? js-number?)

(def INSTRUCTION-WEIGHT 1)
;; Stock QuickJS fires every JS_INTERRUPT_COUNTER_INIT (10000)
;; instructions; the interpreter axis is interruptCount * this.
(def INSTRUCTIONS-PER-INTERRUPT 10000)

;; verbatim-key object literal builder (js-obj is not in the facade
;; emit's vocabulary — measured: it emitted as an unresolved in-ns call).
(defn- -obj [& kvs]
  (let [o (js/Object.)
        n (.-length kvs)]
    (do (loop [i 0]
          (if (< i n)
            (do (vs.core/aset o (vs.core/aget kvs i) (vs.core/aget kvs (+ i 1)))
                (recur (+ i 2)))))
        o)))

;; Gas cost table for bridge functions (verbatim from the JS).
(def gas-costs
  (-obj "add" 1 "sub" 1 "mul" 1 "div" 1 "mod" 1
          "inc" 1 "dec" 1
          "lt" 1 "gt" 1 "lte" 1 "gte" 1 "eq" 2 "identical" 1
          "str" 2 "subs" 2
          "keyword" 2 "symbol" 2
          "get" 3 "nth" 2 "first" 2 "rest" 3 "seq" 3
          "count" 2 "contains" 3 "keys" 5 "vals" 5
          "assoc" 5 "dissoc" 5 "conj" 4 "cons" 3
          "hash_map" 3 "vector" 2
          "map" 5 "filter" 5 "reduce" 5 "mapcat" 5
          "deref" 10 "swap!" 20 "reset!" 20
          "println" 2 "prn" 2
          "_nsGet" 3 "_nsSet" 5
          "_wrapFn" 2))

;; ── object-shape helpers ─────────────────────────────────────────

;; defineProperty getter (derived values the JS classes exposed as
;; `get x()` — consumers read them as plain properties).
(defn- -defGetter [o k f]
  (let [d (js/Object.)]
    (do (set! (.-get d) f)
        (js/Object.defineProperty o k d)
        nil)))

;; Number(x) || 0 — the JS coercion the record fns used: NaN, 0 and -0
;; land on 0; every other number (Infinity included) passes through.
(defn- -numOr0 [x]
  (let [n (js/Number x)]
    (if (js/Number.isNaN n)
      0
      (if (js/Object.is n 0) 0 (if (js/Object.is n -0) 0 n)))))

;; `cid ?? activeCid` — nullish coalescing (null/undefined only).
(defn- -orNullish [a b] (if (nil? a) b a))

;; opts destructuring default (`{...} = {}`).
(defn- -optsOr [opts] (if (nil? opts) (js/Object.) opts))

;; shallow copy for report() (`{ ...o }`).
(defn- -copy [o] (js/Object.assign (js/Object.) o))

;; GasExhausted / MemoryExhausted — js/Error + .name + .meter (the
;; mkValueScriptError precedent; the JS classes were module-private).
(defn- -throwGasExhausted [m]
  (let [e (js/Error. (str "Gas exhausted: " (.-total m) " >= " (.-limit m)))]
    (do (set! (.-name e) "GasExhausted")
        (set! (.-meter e) m)
        (throw e))))
(defn- -throwMemoryExhausted [m]
  (let [e (js/Error. (str "Slab memory exhausted: " (.-liveBytes m) " >= " (.-limit m)))]
    (do (set! (.-name e) "MemoryExhausted")
        (set! (.-meter e) m)
        (throw e))))

;; ── GasMeter ─────────────────────────────────────────────────────
;; Two gas sources: interpreter gas (interrupt count, ~10K instruction
;; granularity) + bridge gas (per host call, weighted by gas-costs).

(defn- -gasTickInterpreter [m]
  (do (set! (.-_interruptCount m) (+ (.-_interruptCount m) 1))
      (.-exhausted m)))

(defn- -gasChargeBridge [m fnName cost]
  (do (set! (.-bridgeGas m) (+ (.-bridgeGas m) cost))
      (set! (.-bridgeCalls m) (+ (.-bridgeCalls m) 1))
      (let [bf (.-byFunction m)
            prev (vs.core/aget bf fnName)]
        (vs.core/aset bf fnName (+ (if (nil? prev) 0 prev) cost)))
      (let [ac (.-_activeCid m)]
        (if (if (nil? ac) false (js/Boolean ac))
          (let [bc (.-byCid m)
                prev (vs.core/aget bc ac)]
            (vs.core/aset bc ac (+ (if (nil? prev) 0 prev) cost)))))
      (if (.-exhausted m) (-throwGasExhausted m))
      nil))

;; charge(op, times?=1) — table-driven; unknown ops cost 0 so callers
;; can tag without adding table rows. Used where the interrupt handler
;; can't be plumbed (CF Workers — L-6).
(defn- -gasCharge [m op times]
  (let [t (if (js/Object.is times js/undefined) 1 times)
        base (vs.core/aget gas-costs op)
        cost (* (if (nil? base) 0 base) t)]
    (if (> cost 0) (-gasChargeBridge m op cost))))

;; chargeWith(op, cost, times?=1) — explicit-weight variant (an
;; environment-specific weight without mutating the shared table).
(defn- -gasChargeWith [m op cost times]
  (let [t (if (js/Object.is times js/undefined) 1 times)]
    (if (if (> cost 0) (> t 0) false)
      (-gasChargeBridge m op (* cost t)))))

(defn- -gasSetActiveCid [m cid]
  (set! (.-_activeCid m) (if (if (nil? cid) false (js/Boolean cid)) cid nil)))

(defn- -gasReport [m]
  (-obj "total" (.-total m)
          "interpreter" (.-interpreterGas m)
          "bridge" (.-bridgeGas m)
          "bridgeCalls" (.-bridgeCalls m)
          "byFunction" (-copy (.-byFunction m))
          "byCid" (-copy (.-byCid m))
          "limit" (.-limit m)
          "interruptCount" (.-_interruptCount m)))

(defn mkGasMeter [limit]
  (let [m (-obj "_vsMeterKind" "gas"
                  "limit" limit
                  "_interruptCount" 0
                  "bridgeGas" 0
                  "bridgeCalls" 0
                  "byFunction" (js/Object.)
                  "byCid" (js/Object.)
                  "_activeCid" nil)]
    (do (-defGetter m "interpreterGas"
                    (fn [] (* (.-_interruptCount m)
                              INSTRUCTIONS-PER-INTERRUPT
                              INSTRUCTION-WEIGHT)))
        (-defGetter m "total" (fn [] (+ (.-interpreterGas m) (.-bridgeGas m))))
        (-defGetter m "exhausted" (fn [] (>= (.-total m) (.-limit m))))
        (set! (.-tickInterpreter m) (fn [] (-gasTickInterpreter m)))
        (set! (.-chargeBridge m) (fn [fnName cost] (-gasChargeBridge m fnName cost)))
        (set! (.-charge m) (fn [op times] (-gasCharge m op times)))
        (set! (.-chargeWith m) (fn [op cost times] (-gasChargeWith m op cost times)))
        (set! (.-setActiveCid m) (fn [cid] (-gasSetActiveCid m cid)))
        (set! (.-report m) (fn [] (-gasReport m)))
        m)))

(defn isGasMeter [x]
  (if (nil? x) false (js/Object.is (.-_vsMeterKind (js/Object x)) "gas")))

;; ── MemoryMeter ──────────────────────────────────────────────────

(defn- -memTrackAlloc [m bytes cid]
  (do (set! (.-bytesAllocated m) (+ (.-bytesAllocated m) bytes))
      (set! (.-allocCount m) (+ (.-allocCount m) 1))
      (if (if (nil? cid) false (js/Boolean cid))
        (let [bc (.-byCid m)
              prev (vs.core/aget bc cid)]
          (vs.core/aset bc cid (+ (if (nil? prev) 0 prev) bytes))))
      (if (> (.-liveBytes m) (.-peakLiveBytes m))
        (set! (.-peakLiveBytes m) (.-liveBytes m)))
      (if (if (> (.-limit m) 0) (> (.-liveBytes m) (.-limit m)) false)
        (-throwMemoryExhausted m))
      nil))

(defn- -memTrackFree [m bytes]
  (do (set! (.-bytesFreed m) (+ (.-bytesFreed m) bytes))
      (set! (.-freeCount m) (+ (.-freeCount m) 1))
      nil))

(defn- -memReport [m]
  (-obj "bytesAllocated" (.-bytesAllocated m)
          "bytesFreed" (.-bytesFreed m)
          "liveBytes" (.-liveBytes m)
          "peakLiveBytes" (.-peakLiveBytes m)
          "allocCount" (.-allocCount m)
          "freeCount" (.-freeCount m)
          "limit" (.-limit m)
          "byCid" (-copy (.-byCid m))))

(defn mkMemoryMeter [limit]
  (let [m (-obj "_vsMeterKind" "memory"
                  "limit" limit
                  "bytesAllocated" 0
                  "bytesFreed" 0
                  "allocCount" 0
                  "freeCount" 0
                  "peakLiveBytes" 0
                  "byCid" (js/Object.))]
    (do (-defGetter m "liveBytes" (fn [] (- (.-bytesAllocated m) (.-bytesFreed m))))
        (set! (.-trackAlloc m) (fn [bytes cid] (-memTrackAlloc m bytes cid)))
        (set! (.-trackFree m) (fn [bytes] (-memTrackFree m bytes)))
        (set! (.-report m) (fn [] (-memReport m)))
        m)))

(defn isMemoryMeter [x]
  (if (nil? x) false (js/Object.is (.-_vsMeterKind (js/Object x)) "memory")))

;; ── NetworkMeter — bytes in/out with CID + peer attribution ──────

(defn- -netEnsureCid [m cid]
  (if (if (nil? cid) true (not (js/Boolean cid)))
    nil
    (let [bc (.-byCid m)]
      (do (if (nil? (vs.core/aget bc cid))
            (vs.core/aset bc cid (-obj "in" 0 "out" 0 "reqIn" 0 "reqOut" 0)))
          (vs.core/aget bc cid)))))

(defn- -netEnsurePeer [m peer]
  (if (if (nil? peer) true (not (js/Boolean peer)))
    nil
    (let [bp (.-byPeer m)]
      (do (if (nil? (vs.core/aget bp peer))
            (vs.core/aset bp peer (-obj "in" 0 "out" 0)))
          (vs.core/aget bp peer)))))

(defn- -netRecordIn [m bytes opts]
  (let [o (-optsOr opts)
        n (-numOr0 bytes)]
    (do (set! (.-bytesIn m) (+ (.-bytesIn m) n))
        (if (js/Boolean (.-request o))
          (set! (.-requestsIn m) (+ (.-requestsIn m) 1)))
        (let [c (-netEnsureCid m (-orNullish (.-cid o) (.-_activeCid m)))]
          (if c (do (set! (.-in c) (+ (.-in c) n))
                    (if (js/Boolean (.-request o))
                      (set! (.-reqIn c) (+ (.-reqIn c) 1))))))
        (let [p (-netEnsurePeer m (.-peer o))]
          (if p (set! (.-in p) (+ (.-in p) n))))
        nil)))

(defn- -netRecordOut [m bytes opts]
  (let [o (-optsOr opts)
        n (-numOr0 bytes)]
    (do (set! (.-bytesOut m) (+ (.-bytesOut m) n))
        (if (js/Boolean (.-request o))
          (set! (.-requestsOut m) (+ (.-requestsOut m) 1)))
        (let [c (-netEnsureCid m (-orNullish (.-cid o) (.-_activeCid m)))]
          (if c (do (set! (.-out c) (+ (.-out c) n))
                    (if (js/Boolean (.-request o))
                      (set! (.-reqOut c) (+ (.-reqOut c) 1))))))
        (let [p (-netEnsurePeer m (.-peer o))]
          (if p (set! (.-out p) (+ (.-out p) n))))
        nil)))

(defn- -netReport [m]
  (-obj "bytesIn" (.-bytesIn m)
          "bytesOut" (.-bytesOut m)
          "requestsIn" (.-requestsIn m)
          "requestsOut" (.-requestsOut m)
          "byCid" (-copy (.-byCid m))
          "byPeer" (-copy (.-byPeer m))))

(defn- -netReset [m]
  (do (set! (.-bytesIn m) 0)
      (set! (.-bytesOut m) 0)
      (set! (.-requestsIn m) 0)
      (set! (.-requestsOut m) 0)
      (set! (.-byCid m) (js/Object.))
      (set! (.-byPeer m) (js/Object.))
      nil))

(defn mkNetworkMeter []
  (let [m (-obj "_vsMeterKind" "network"
                  "bytesIn" 0
                  "bytesOut" 0
                  "requestsIn" 0
                  "requestsOut" 0
                  "byCid" (js/Object.)
                  "byPeer" (js/Object.)
                  "_activeCid" nil)]
    (do (set! (.-setActiveCid m)
              (fn [cid] (set! (.-_activeCid m)
                              (if (if (nil? cid) false (js/Boolean cid)) cid nil))))
        (set! (.-recordIn m) (fn [bytes opts] (-netRecordIn m bytes opts)))
        (set! (.-recordOut m) (fn [bytes opts] (-netRecordOut m bytes opts)))
        (set! (.-report m) (fn [] (-netReport m)))
        (set! (.-reset m) (fn [] (-netReset m)))
        m)))

(defn isNetworkMeter [x]
  (if (nil? x) false (js/Object.is (.-_vsMeterKind (js/Object x)) "network")))

;; ── StorageMeter — per-tier persisted bytes (L1..L4) ─────────────
;; Only L3 + L4 count as "persisted" for billing; L1/L2 are RAM-class
;; (they show up on MemoryMeter already).

(defn- -stoValidTier [t]
  (if (js/Object.is t "L1") true
    (if (js/Object.is t "L2") true
      (if (js/Object.is t "L3") true (js/Object.is t "L4")))))

(defn- -stoEnsureCid [m cid]
  (if (if (nil? cid) true (not (js/Boolean cid)))
    nil
    (let [bc (.-byCid m)]
      (do (if (nil? (vs.core/aget bc cid))
            (vs.core/aset bc cid (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0 "reads" 0 "writes" 0)))
          (vs.core/aget bc cid)))))

(defn- -stoRecordWrite [m tier bytes opts]
  (if (not (-stoValidTier tier))
    nil
    (let [o (-optsOr opts)
          n (-numOr0 bytes)
          tb (.-tierBytes m)
          tw (.-tierWrites m)]
      (do (vs.core/aset tb tier (+ (vs.core/aget tb tier) n))
          (vs.core/aset tw tier (+ (vs.core/aget tw tier) 1))
          (let [c (-stoEnsureCid m (-orNullish (.-cid o) (.-_activeCid m)))]
            (if c (do (vs.core/aset c tier (+ (vs.core/aget c tier) n))
                      (set! (.-writes c) (+ (.-writes c) 1)))))
          nil))))

(defn- -stoRecordRead [m tier bytes opts]
  (if (not (-stoValidTier tier))
    nil
    (let [o (-optsOr opts)
          tr (.-tierReads m)]
      ;; bytes tracked on write; reads count events (the JS discarded n).
      (do (vs.core/aset tr tier (+ (vs.core/aget tr tier) 1))
          (let [c (-stoEnsureCid m (-orNullish (.-cid o) (.-_activeCid m)))]
            (if c (set! (.-reads c) (+ (.-reads c) 1))))
          nil))))

(defn- -stoReport [m]
  (-obj "tierBytes" (-copy (.-tierBytes m))
          "tierReads" (-copy (.-tierReads m))
          "tierWrites" (-copy (.-tierWrites m))
          "persistedBytes" (.-persistedBytes m)
          "byCid" (-copy (.-byCid m))))

(defn- -stoReset [m]
  (do (set! (.-tierBytes m) (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0))
      (set! (.-tierReads m) (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0))
      (set! (.-tierWrites m) (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0))
      (set! (.-byCid m) (js/Object.))
      nil))

(defn mkStorageMeter []
  (let [m (-obj "_vsMeterKind" "storage"
                  "tierBytes" (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0)
                  "tierReads" (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0)
                  "tierWrites" (-obj "L1" 0 "L2" 0 "L3" 0 "L4" 0)
                  "byCid" (js/Object.)
                  "_activeCid" nil)]
    (do (-defGetter m "persistedBytes"
                    (fn [] (+ (vs.core/aget (.-tierBytes m) "L3") (vs.core/aget (.-tierBytes m) "L4"))))
        (set! (.-setActiveCid m)
              (fn [cid] (set! (.-_activeCid m)
                              (if (if (nil? cid) false (js/Boolean cid)) cid nil))))
        (set! (.-recordWrite m) (fn [tier bytes opts] (-stoRecordWrite m tier bytes opts)))
        (set! (.-recordRead m) (fn [tier bytes opts] (-stoRecordRead m tier bytes opts)))
        (set! (.-report m) (fn [] (-stoReport m)))
        (set! (.-reset m) (fn [] (-stoReset m)))
        m)))

(defn isStorageMeter [x]
  (if (nil? x) false (js/Object.is (.-_vsMeterKind (js/Object x)) "storage")))

;; ── unified three-axis snapshot ──────────────────────────────────

(defn- -runtimeDefault []
  (try
    (let [p (.-process js/globalThis)
          env (if (nil? p) nil (.-env p))
          hostname (if (nil? env)
                     nil
                     (if (js/Boolean (.-HOSTNAME env)) (.-HOSTNAME env) nil))]
      (-obj "id" (let [rid (if (nil? env) nil (.-VS_RUNTIME_ID env))]
                     (if (js/Boolean rid) rid (if (js/Boolean hostname) hostname "unknown")))
              "role" (let [role (if (nil? env) nil (.-VS_RUNTIME_ROLE env))]
                       (if (js/Boolean role) role "unknown"))
              "stack" (let [st (if (nil? env) nil (.-VS_STACK env))]
                        (if (js/Boolean st) st nil))
              "pid" (let [pid (if (nil? p) nil (.-pid p))]
                      (if (js/Boolean pid) pid nil))))
    (catch :default _e
      (-obj "id" "unknown" "role" "unknown" "stack" nil "pid" nil))))

(defn- -reportOrNull [x]
  (if (if (nil? x) false (js-fn? (.-report x))) (.report x) nil))

(defn- -snapshotNow [meters opts]
  (let [ms (-optsOr meters)
        o (-optsOr opts)
        rt (if (nil? (.-runtime o)) (-runtimeDefault) (.-runtime o))]
    (-obj "ts" (js/Date.now)
            "compute" (-reportOrNull (.-gas ms))
            "memory" (-reportOrNull (.-memory ms))
            "storage" (-reportOrNull (.-storage ms))
            "network" (-reportOrNull (.-network ms))
            "runtime" rt)))

;; delta(prev, curr) — per-key numeric diff so each emission is a delta
;; over the prior rather than a cumulative total that would mask bursts.
(defn- -diffByKey [prev curr preserveKeys]
  (if (if (nil? prev) true (nil? curr))
    (if (nil? curr) (if (nil? prev) nil prev) curr)
    (let [out (js/Object.)
          ks (js/Object.keys curr)
          n (.-length ks)]
      (do (loop [i 0]
            (if (< i n)
              (do (let [k (vs.core/aget ks i)
                        a (vs.core/aget curr k)
                        b (vs.core/aget prev k)]
                    (if (.includes preserveKeys k)
                      (vs.core/aset out k a)
                      (if (if (js-number? a) (js-number? b) false)
                        (vs.core/aset out k (- a b))
                        (if (if (nil? a)
                              false
                              (if (-hostObj? a) (not (js/Array.isArray a)) false))
                          (vs.core/aset out k (-diffByKey (if (nil? b) (js/Object.) b) a preserveKeys))
                          (vs.core/aset out k a)))))
                  (recur (+ i 1)))))
          out))))

;; typeof x === 'number' / Object(x) === x (the analyzer_host idiom —
;; local replicas; a facade ns cannot reach jit_host's privates).
(defn- js-number? [x]
  (if (nil? x)
    false
    (if (js/Number.isFinite x)
      true
      (if (js/Number.isNaN x)
        true
        (if (js/Object.is x js/Infinity) true (js/Object.is x (- 0 js/Infinity)))))))
(defn- -hostObj? [x]
  (if (nil? x) false (js/Object.is (js/Object x) x)))
(defn- js-fn? [x] (instance? js/Function x))

(defn- -snapshotDelta [prev curr]
  (if (nil? prev)
    curr
    (-obj "ts" (.-ts curr)
            "compute" (-diffByKey (.-compute prev) (.-compute curr) (js/Array.))
            "memory" (-diffByKey (.-memory prev) (.-memory curr)
                                 (js/Array. "liveBytes" "peakLiveBytes" "limit"))
            "storage" (-diffByKey (.-storage prev) (.-storage curr) (js/Array.))
            "network" (-diffByKey (.-network prev) (.-network curr) (js/Array.))
            "runtime" (.-runtime curr))))

;; MeterSnapshot as a DATA export so the JS call shape
;; (MeterSnapshot.now / MeterSnapshot.delta) survives verbatim.
(def MeterSnapshot
  (let [o (js/Object.)]
    (do (set! (.-now o) (fn [meters opts] (-snapshotNow meters opts)))
        (set! (.-delta o) (fn [prev curr] (-snapshotDelta prev curr)))
        (set! (.-_defaultRuntime o) (fn [] (-runtimeDefault)))
        o)))

;; emitMeterSnapshot(sink, meters, {period?, runtime?, prev?}) → takes a
;; live snapshot, diffs against prev if supplied, writes the :events
;; record to the E-1 sink, resolves to the (pre-delta) snapshot so the
;; caller can pass it as prev next time. Promise contract identical to
;; the JS async fn; built as a .then chain (facade targets refuse
;; hasAwait) — the sink-less arm resolves immediately.
(defn- -emitSnapReturn [snap _emitResult] snap)

(defn emitMeterSnapshot [sink meters opts]
  (let [o (-optsOr opts)
        period (if (nil? (.-period o)) "15s" (.-period o))
        snap (-snapshotNow meters o)
        prev (.-prev o)
        body (if (js/Boolean prev) (-snapshotDelta prev snap) snap)]
    (do (vs.core/aset body ":period" period)
        (if (if (nil? sink) false (js-fn? (.-emit sink)))
          (.then (js/Promise.resolve (.emit sink ":events" ":vs.infra.meter/snapshot" body))
                 (.bind -emitSnapReturn nil snap))
          (js/Promise.resolve snap)))))
