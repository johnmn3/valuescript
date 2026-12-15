(ns vs.meter
  "vs.meter — the gas and network meters of a worker, native .vs (L18 M6; the port of vs.sandbox-meter's GasMeter and
   NetworkMeter off JavaScript objects). A meter is a plain map and every function is pure: it takes a meter and
   answers the next one, so a program keeps a meter in an atom (`swap!`) and nothing here is a JS object, a getter or a
   method member. A report is a map with string keys, the shape the L-6 calibration poller reads off /snapshot.

   GAS. Two sources, as in vs.sandbox-meter: interpreter gas (the interrupt count times INSTRUCTIONS-PER-INTERRUPT)
   and bridge gas (each host call weighted by GAS-COSTS, or by the caller's own weight: gas-charge-with /
   gas-charge-bridge). Bridge gas is also attributed per function and, when a CID is active (gas-set-active-cid), per
   CID. A charge whose cost is not a finite number (NaN: a `?n=abc` weight) is dropped, so one bad request cannot
   poison the counters for good — vs.sandbox-meter added the NaN and kept it until a reset. The limit is enforced by
   gas-check!, which throws the ex-info {:vs-type \"GasExhausted\"}.

   NETWORK. Bytes in and out, split per CID and per peer (net-record-in / net-record-out take {:cid :peer :request}):
   the CID's slot is {\"in\" \"out\" \"reqIn\" \"reqOut\"}, the peer's {\"in\" \"out\"}. A byte count that is not a number
   (NaN) counts 0; an absent or empty CID / peer is not attributed.

   No clock, no host call and no module-level state: the meters are values."
  {:vs/lang true})

(def INSTRUCTION-WEIGHT 1)
;; Stock QuickJS fires every JS_INTERRUPT_COUNTER_INIT (10000) instructions; the interpreter axis is count * this.
(def INSTRUCTIONS-PER-INTERRUPT 10000)

;; Gas cost table for bridge functions (verbatim from vs.sandbox-meter).
(def GAS-COSTS
  {"add" 1 "sub" 1 "mul" 1 "div" 1 "mod" 1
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
   "_wrapFn" 2})

;; ── helpers ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- -nan?
  "is x NaN: the one number neither below nor at-or-above 0"
  [x]
  (and (number? x) (not (< x 0)) (not (>= x 0))))

(defn- -finite? [x]
  (and (number? x) (not (-nan? x)) (not= x (/ 1 0.0)) (not= x (/ -1 0.0))))

(defn- -num-or-0
  "x as a count: a non-number and NaN read as 0 (Infinity passes, as Number(x) || 0 let it)"
  [x]
  (if (or (not (number? x)) (-nan? x)) 0 x))

(defn- -present?
  "a CID or peer that names something (not nil, not \"\")"
  [x]
  (and (some? x) (not= x "") (not (false? x))))

(defn- -add [m k n] (assoc m k (+ (get m k 0) n)))

;; ── gas ──────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn gas-meter
  "a gas meter with `limit` (the total gas at which it is exhausted)"
  [limit]
  {:limit limit :interrupt-count 0 :bridge-gas 0 :bridge-calls 0 :by-function {} :by-cid {} :active-cid nil})

(defn gas-interpreter-gas [m] (* (:interrupt-count m) INSTRUCTIONS-PER-INTERRUPT INSTRUCTION-WEIGHT))
(defn gas-total [m] (+ (gas-interpreter-gas m) (:bridge-gas m)))
(defn gas-exhausted? [m] (>= (gas-total m) (:limit m)))

(defn gas-tick-interpreter
  "the meter after one interpreter interrupt"
  [m]
  (update m :interrupt-count inc))

(defn gas-set-active-cid
  "the meter with `cid` active (bridge gas is attributed to it); nil or \"\" clears it"
  [m cid]
  (assoc m :active-cid (if (-present? cid) cid nil)))

(defn gas-charge-bridge
  "the meter after `cost` of bridge gas for function `fn-name`: the total, the call count, the per-function split and,
   with an active CID, that CID's split. A cost that is not a finite number charges nothing."
  [m fn-name cost]
  (if (-finite? cost)
    (let [m  (-> m
                 (update :bridge-gas + cost)
                 (update :bridge-calls inc)
                 (update :by-function -add fn-name cost))
          ac (:active-cid m)]
      (if (-present? ac) (update m :by-cid -add ac cost) m))
    m))

(defn gas-charge
  "charge(op, times = 1): the op's GAS-COSTS weight times `times`; an op the table lacks costs 0 (callers can tag
   without adding rows), and a zero cost is not recorded"
  ([m op] (gas-charge m op 1))
  ([m op times]
   (let [t    (if (nil? times) 1 times)
         base (get GAS-COSTS op)
         cost (* (if (nil? base) 0 base) t)]
     (if (> cost 0) (gas-charge-bridge m op cost) m))))

(defn gas-charge-with
  "chargeWith(op, cost, times = 1): an explicit weight (an environment-specific one, without touching the shared
   table); nothing is charged unless cost and times are both positive"
  ([m op cost] (gas-charge-with m op cost 1))
  ([m op cost times]
   (let [t (if (nil? times) 1 times)]
     (if (and (> cost 0) (> t 0)) (gas-charge-bridge m op (* cost t)) m))))

(defn gas-check!
  "throws ex-info {:vs-type \"GasExhausted\" :total :limit} when the meter is exhausted; the meter otherwise"
  [m]
  (if (gas-exhausted? m)
    (throw (ex-info (str "Gas exhausted: " (gas-total m) " >= " (:limit m))
                    {:vs-type "GasExhausted" :total (gas-total m) :limit (:limit m)}))
    m))

(defn gas-reset
  "the meter with its bridge counters zeroed (the interrupt count, the limit and the active CID stay)"
  [m]
  (assoc m :bridge-gas 0 :bridge-calls 0 :by-function {} :by-cid {}))

(defn gas-report
  "the meter as the poller reads it: {\"total\" \"interpreter\" \"bridge\" \"bridgeCalls\" \"byFunction\" \"byCid\" \"limit\"
   \"interruptCount\"}"
  [m]
  {"total"          (gas-total m)
   "interpreter"    (gas-interpreter-gas m)
   "bridge"         (:bridge-gas m)
   "bridgeCalls"    (:bridge-calls m)
   "byFunction"     (:by-function m)
   "byCid"          (:by-cid m)
   "limit"          (:limit m)
   "interruptCount" (:interrupt-count m)})

(defn gas-of-cid
  "the bridge gas attributed to `cid` so far (0 when none)"
  [m cid]
  (-num-or-0 (get (:by-cid m) cid)))

;; ── network ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn net-meter
  "a network meter, all counters zero"
  []
  {:bytes-in 0 :bytes-out 0 :requests-in 0 :requests-out 0 :by-cid {} :by-peer {} :active-cid nil})

(defn net-set-active-cid
  "the meter with `cid` active (a record with no :cid of its own is attributed to it); nil or \"\" clears it"
  [m cid]
  (assoc m :active-cid (if (-present? cid) cid nil)))

(defn- -net-record
  [m in? bytes opts]
  (let [n        (-num-or-0 bytes)
        bytes-k  (if in? :bytes-in :bytes-out)
        req-k    (if in? :requests-in :requests-out)
        dir      (if in? "in" "out")
        req-dir  (if in? "reqIn" "reqOut")
        request? (boolean (get opts :request))
        cid      (let [c (get opts :cid)] (if (nil? c) (:active-cid m) c))
        peer     (get opts :peer)
        m        (update m bytes-k + n)
        m        (if request? (update m req-k inc) m)
        m        (if (-present? cid)
                   (update m :by-cid
                           (fn [bc]
                             (let [slot (get bc cid {"in" 0 "out" 0 "reqIn" 0 "reqOut" 0})
                                   slot (-add slot dir n)
                                   slot (if request? (-add slot req-dir 1) slot)]
                               (assoc bc cid slot))))
                   m)]
    (if (-present? peer)
      (update m :by-peer
              (fn [bp] (assoc bp peer (-add (get bp peer {"in" 0 "out" 0}) dir n))))
      m)))

(defn net-record-in
  "the meter after `bytes` received; opts {:cid :peer :request true}"
  ([m bytes] (-net-record m true bytes nil))
  ([m bytes opts] (-net-record m true bytes opts)))

(defn net-record-out
  "the meter after `bytes` sent; opts {:cid :peer :request true}"
  ([m bytes] (-net-record m false bytes nil))
  ([m bytes opts] (-net-record m false bytes opts)))

(defn net-reset
  "the meter with every counter zeroed (the active CID stays)"
  [m]
  (assoc m :bytes-in 0 :bytes-out 0 :requests-in 0 :requests-out 0 :by-cid {} :by-peer {}))

(defn net-report
  "the meter as the poller reads it: {\"bytesIn\" \"bytesOut\" \"requestsIn\" \"requestsOut\" \"byCid\" \"byPeer\"}"
  [m]
  {"bytesIn"     (:bytes-in m)
   "bytesOut"    (:bytes-out m)
   "requestsIn"  (:requests-in m)
   "requestsOut" (:requests-out m)
   "byCid"       (:by-cid m)
   "byPeer"      (:by-peer m)})
