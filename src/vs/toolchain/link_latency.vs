(ns vs.toolchain.link-latency
  "vs.toolchain.link-latency — the pure half of toolchain/link-latency.vs (campaign item 10): the distribution of the
   per-edit times, the parse of THE SESSION's rows under vs-embed --exec-load abi, and the gate's verdict. No host
   call, no records: the tool owns the pipe and the clock; this namespace owns the arithmetic and the reading, so the
   suite (test/vs/link_latency_test.vs) can pin both.

   Rows read (docs/dynamic-link-abi.md §6; toolchain/fast-loop's reading): for request id <sid> and its stat fence
   <fid> —
     S <fid> …                      the fence: every row of the request is out
     R <sid> f2 … f6 <text…>        the answer: the text after the seventh field
     E <sid> f2 … f6 <text…>        a refusal: E:<text>, and the row is bad
     D <sid> f2 f3 f4 <µs> … -      THE SESSION's compile of the request (the D row whose last field is -), field 5
     Q <sid> f2 <µs> …              the embedder's install of the request's records, field 3
     X … · L … ran-trapped …        bad, whichever request
   Times are integers in µs; ms prints them with one decimal." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]))

;; ── numbers ──────────────────────────────────────────────────────────────────────────────────────────────────────
(defn ms
  "µs as milliseconds with one decimal, rounded half up: 36153 -> \"36.2\""
  [us]
  (let [t (quot (+ us 50) 100)] (str (quot t 10) "." (rem t 10))))

(defn rank
  "the nearest-rank q-quantile (q in percent) of the sorted vector v: v[ceil(q n / 100) - 1], clamped to v"
  [v q]
  (let [n (count v) i (dec (quot (+ (* q n) 99) 100))]
    (nth v (max 0 (min (dec n) i)))))

(defn summary
  "{:n :min :med :p95 :max :mean} of the numbers xs (µs); all 0 for none"
  [xs]
  (let [v (vec (sort xs)) n (count v)]
    (if (zero? n)
      {:n 0 :min 0 :med 0 :p95 0 :max 0 :mean 0}
      {:n n :min (first v) :med (rank v 50) :p95 (rank v 95) :max (peek v) :mean (quot (reduce + 0 v) n)})))

(defn stat-line
  "the LL-STAT row of the edits es (maps with :us :ur :dus :qus) under label"
  [label es]
  (let [t (summary (map :us es)) a (summary (map :ur es)) c (summary (map :dus es)) l (summary (map :qus es))]
    (str "LL-STAT " label " n " (:n t)
         " total min " (ms (:min t)) " med " (ms (:med t)) " p95 " (ms (:p95 t)) " max " (ms (:max t)) " mean " (ms (:mean t))
         " · answered min " (ms (:min a)) " med " (ms (:med a)) " p95 " (ms (:p95 a)) " max " (ms (:max a))
         " · compile med " (ms (:med c)) " p95 " (ms (:p95 c))
         " · load med " (ms (:med l)) " p95 " (ms (:p95 l)) " ms")))

;; ── rows ─────────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- fields [row] (str/split row #" "))

(defn- field [f i] (when (< i (count f)) (nth f i)))

(defn- uint [x] (or (when (string? x) (s/parse-uint x)) 0))

(defn row-event
  "what row says about request sid (its fence fid; both strings): {:kind :fence} · {:kind :answer :ans t} ·
   {:kind :refused :ans \"E:<t>\" :row row} · {:kind :compile :us n} · {:kind :load :us n} · {:kind :bad :row row} ·
   nil (a row of no consequence: V T P Y K J, another request's, …)"
  [row sid fid]
  (let [f (fields row) tag (first f) rid (field f 1) mine (= rid sid)]
    (cond
      (and (= tag "S") (= rid fid)) {:kind :fence}
      (and mine (= tag "R")) {:kind :answer :ans (str/join " " (drop 7 f))}
      (and mine (= tag "E")) {:kind :refused :ans (str "E:" (str/join " " (drop 7 f))) :row row}
      (and mine (= tag "D") (= (peek f) "-")) {:kind :compile :us (uint (field f 5))}
      (and mine (= tag "Q")) {:kind :load :us (uint (field f 3))}
      (or (= tag "X") (and (= tag "L") (str/includes? row "ran-trapped"))) {:kind :bad :row row}
      :else nil)))

(def empty-request {:ans nil :dus 0 :qus 0 :bad [] :ud 0 :ur 0})

(defn fold-event
  "acc (empty-request to begin) after event ev, seen t µs after the request's write: the answer and its arrival
   (:ur), the compile µs and its D row's arrival (:ud), the install µs, the bad rows"
  [acc ev t]
  (case (:kind ev)
    :answer (assoc acc :ans (:ans ev) :ur t)
    :refused (assoc acc :ans (:ans ev) :ur t :bad (conj (:bad acc) (:row ev)))
    :compile (assoc acc :dus (:us ev) :ud t)
    :load (assoc acc :qus (:us ev))
    :bad (assoc acc :bad (conj (:bad acc) (:row ev)))
    acc))

(defn read-request
  "the rows [[row t] …] of one request (t: µs after its write) folded through its fence: the request's map with
   :us the fence's t, or :eof true when the rows end first"
  [timed-rows sid fid]
  (loop [rs (seq timed-rows) acc empty-request last-t 0]
    (if (nil? rs)
      (assoc acc :us last-t :eof true)
      (let [[row t] (first rs) ev (row-event row sid fid)]
        (if (= (:kind ev) :fence)
          (assoc acc :us t)
          (recur (next rs) (fold-event acc ev t) t))))))

;; ── the gate ─────────────────────────────────────────────────────────────────────────────────────────────────────
(def bar
  "THE BAR, accepted by John on 2026-11-29 at 5:32 PM ET (item 10): every answer right, no E / X / ran-trapped row, the
   p95 of the per-edit total <= 250 ms, every edit < 1000 ms. The gate's defaults; check-link-latency takes both as
   parameters"
  {:p95-ms 250 :max-ms 1000 :accepted "John, 2026-11-29 5:32 PM ET"})

(defn verdict
  "the gate over the edits es (maps with :ok :bad :us), expected the count of edits the run asked for: GREEN iff every
   edit ran and answered right, no bad row, the p95 of :us <= p95-ms and every :us < max-ms ->
   {:green :right :n :bad :p95 :max :line}"
  [es expected p95-ms max-ms]
  (let [right (count (filter :ok es))
        bad (reduce + 0 (map (fn [e] (count (:bad e))) es))
        t (summary (map :us es))
        green (and (= right (count es)) (= (count es) expected) (pos? expected) (zero? bad)
                   (<= (:p95 t) (* 1000 p95-ms)) (< (:max t) (* 1000 max-ms)))]
    {:green green :right right :n (count es) :bad bad :p95 (:p95 t) :max (:max t)
     :line (str "LINK-LATENCY: " right "/" (count es) " right · " bad " bad rows · total p95 " (ms (:p95 t))
                " ms (gate <= " p95-ms ") · max " (ms (:max t)) " ms (gate < " max-ms ") -> " (if green "GREEN" "RED"))}))

(defn check-line
  "the named gate's last line for verdict v under the bar (p95-ms, max-ms)"
  [v p95-ms max-ms]
  (str "check-link-latency: " (if (:green v) "PASS" "FAIL") " · bar p95 <= " p95-ms " ms, every edit < " max-ms " ms · "
       (:right v) "/" (:n v) " right · " (:bad v) " bad rows · p95 " (ms (:p95 v)) " · max " (ms (:max v))))
