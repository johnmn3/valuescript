(ns vs.toolchain.museum
  "vs.toolchain.museum — the pure half of toolchain/museum.vs, the museum's runner in the language (test/perf/museum: run.sh,
   lib/harness.sh, lib/gen.py, lib/peer.py and lib/render.py ported; operator, 2026-11-23: \"no bash or python in our
   pipeline\"). Everything here is suite-tested (test/vs/museum_test.vs); the host side — the probe's process, the
   loopback peer, the clock, the files — is vs.toolchain.museum-run's.

   - THE INPUTS (lib/gen.py): `gen` makes the same bytes as gen.py for every KIND and N — the same LCG
     (x <- (x * 1103515245 + 12345) mod 2^31, a draw (x >> 8) mod k), the same tables drawn in the same order (400
     stations, 250 products, 120 paths, 3000 vocabulary words, each drawn whatever the kind), the same lines. The JVM
     reference hashes (refs.tsv) were made over gen.py's files, so a probe whose hash matches proves the input equal.
   - THE HASH (harness.sh exec_probe): sha256 over the probe's stdout minus its `#museum` lines (each kept line with its
     newline, as `grep -v` writes it), then the bytes of its output file or of what the peer received; first 16 hex.
   - THE ROW (run.sh one): builder, date ET, probe, size, n, switches (spaces as commas), workers, hash ok
     (fail · noref · yes · NO against refs.tsv), hash, allocs, units, allocs/unit (%.2f), ns/unit (%.0f), load1,
     timing valid (load1 < 3), rc — tab-separated, the header run.sh writes.
   - THE BOARD (lib/render.py): SCOREBOARD.md from results.tsv, manifest.tsv and refs.tsv, line for line." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.sha256 :as sha])
  (:refer-clojure :exclude [aget aset make-array]))

;; ── THE INPUTS: lib/gen.py ──────────────────────────────────────────────────────────────────────────────────────────

(def syl ["ka" "lo" "mi" "ra" "su" "te" "vo" "ne" "pa" "di" "zu" "ho" "be" "ga" "fi" "yo"])
(def regions ["north" "south" "east" "west" "central" "islands"])
(def methods ["GET" "GET" "GET" "POST" "PUT"])
(def statuses (into (vec (repeat 14 200)) [201 204 301 302 304 400 403 404 404 500]))
(def seeds {"brc" 1 "sales" 2 "log" 3 "words" 4})

(defn lcg "gen.py's Lcg(seed): a one-cell state" [seed] (let [a (make-array 1)] (aset a 0 seed) a))

(defn draw!
  "gen.py Lcg.next(k): x <- (x * 1103515245 + 12345) mod 2^31, then (x >> 8) mod k. The product is taken in two halves
   of the multiplier (1103515245 = 16838 * 2^16 + 20077), each below 2^47: MEASURED 2026-11-30, the one-product form
   drew the second number wrong in the compiled tool (x1 = 1103527590, x1 * 1103515245 ~ 1.2e18 did not come out exact;
   its brc s input hashed e7658647e1ef0543 on both VS and the JVM, refs.tsv dae15b5a9f705e97), where a product below
   2^47 is exact (13623643882861110 printed exactly)"
  [r k]
  (let [x (aget r 0)
        lo (* x 20077)
        hi (mod (* x 16838) 32768)
        x (mod (+ lo (* hi 65536) 12345) 2147483648)]
    (aset r 0 x)
    (mod (quot x 256) k)))

(defn word
  "gen.py word(r, lo, hi): lo + next(hi - lo + 1) syllables, each drawn after the count"
  [r lo hi]
  (let [n (+ lo (draw! r (+ (- hi lo) 1)))]
    (loop [i 0 acc ""] (if (< i n) (recur (inc i) (str acc (nth syl (draw! r 16)))) acc))))

(defn- capitalize [s] (if (= s "") s (str (str/upper-case (subs s 0 1)) (str/lower-case (subs s 1)))))

(defn- two [n] (if (< n 10) (str "0" n) (str n)))

(defn tables
  "gen.py gen's tables, drawn in its order whatever the kind: stations, products, paths, vocab"
  [r]
  (let [stations (vec (for [_ (range 400)] (capitalize (word r 2 4))))
        products (vec (for [_ (range 250)] (word r 1 3)))
        paths (vec (for [_ (range 120)] (let [a (word r 1 2) b (word r 1 3)] (str "/" a "/" b))))
        vocab (vec (for [_ (range 3000)] (word r 1 3)))]
    {:stations stations :products products :paths paths :vocab vocab}))

(defn- line!
  [kind r t]
  (cond
    (= kind "brc")
    (let [x (- (draw! r 1999) 999) s (if (< x 0) "-" "") a (if (< x 0) (- x) x)
          st (nth (:stations t) (draw! r 400))]
      (str st ";" s (quot a 10) "." (rem a 10) "\n"))
    (= kind "sales")
    (let [g (nth regions (draw! r 6)) p (nth (:products t) (draw! r 250)) q (+ 1 (draw! r 12)) c (+ 99 (draw! r 50000))]
      (str g "," p "," q "," c "\n"))
    (= kind "log")
    (let [a (draw! r 4) b (draw! r 256) c (draw! r 256)
          hh (draw! r 24) mm (draw! r 60) ss (draw! r 60)
          m (nth methods (draw! r 5)) p (nth (:paths t) (draw! r 120))
          st (nth statuses (draw! r (count statuses))) sz (draw! r 90000)]
      (str "10." a "." b "." c " - - [24/Nov/2026:" (two hh) ":" (two mm) ":" (two ss) "] \"" m " " p " HTTP/1.1\" " st " " sz "\n"))
    :else
    (let [k (+ 4 (draw! r 12)) v (:vocab t)]
      (str (str/join " " (for [_ (range k)] (let [i (draw! r 3000) j (draw! r 3000)] (nth v (min i j))))) "\n"))))

(defn gen
  "the bytes gen.py KIND N writes: N lines of KIND (brc · sales · log · words); nil for an unknown kind"
  [kind n]
  (when-let [seed (get seeds kind)]
    (let [r (lcg seed) t (tables r) out (make-array n)]
      (loop [i 0] (when (< i n) (aset out i (line! kind r t)) (recur (inc i))))
      (apply str out))))

;; ── THE MANIFEST, THE REFS ──────────────────────────────────────────────────────────────────────────────────────────

(defn tsv-rows "a tsv's rows (fields), its `#` lines and empty lines dropped" [text]
  (vec (keep (fn [l] (when (and (not= l "") (not (str/starts-with? l "#"))) (str/split l #"\t" -1))) (str/split-lines text))))

(defn manifest-rows
  "harness.sh manifest_rows: the manifest's rows [id category file mode input n_s n_m lanes] whose id the regex `re`
   finds (awk's `$1 ~ re`)"
  [text re]
  (let [p (re-pattern (or re "."))] (vec (filter (fn [row] (re-find p (first row))) (tsv-rows text)))))

(defn size-n "the n of size `sz` in a manifest row: n_m for m, n_s for any other" [row sz] (if (= sz "m") (nth row 6) (nth row 5)))

(defn ref-of
  "run.sh's reference: the hash of the last refs.tsv row with this id, size and n; nil with none"
  [refs-text id sz n]
  (last (keep (fn [[i s nn h]] (when (and (= i id) (= s sz) (= nn (str n))) h)) (tsv-rows refs-text))))

;; ── THE HASH, THE META ──────────────────────────────────────────────────────────────────────────────────────────────

(defn- lines-of "the lines of s, each without its newline; a last line without one is still a line" [s]
  (if (= s "") [] (let [v (str/split s #"\n" -1)] (if (= (last v) "") (pop v) v))))

(defn museum-line? [l] (str/starts-with? l "#museum"))

(defn hashed-bytes
  "the bytes harness.sh hashes: `grep -v '^#museum'` of stdout (each kept line with its newline), then `out` (the
   output file's or the peer's bytes; nil: none)"
  [stdout out]
  (str (apply str (map (fn [l] (str l "\n")) (remove museum-line? (lines-of stdout)))) (or out "")))

(defn hash16 "the first 16 hex digits of the sha256 of the bytes of s" [s] (subs (sha/hex s) 0 16))

(defn probe-hash "harness.sh's hash of one run" [stdout out] (hash16 (hashed-bytes stdout out)))

(defn meta-of
  "the last `#museum units U allocs A ns T` line's numbers as harness.sh's `set -- $meta` reads them: {:units U
   :allocs A :ns T} (strings; \"0\" when absent); nil when stdout has no #museum line"
  [stdout]
  (when-let [m (last (filter museum-line? (lines-of stdout)))]
    (let [w (vec (remove (fn [x] (= x "")) (str/split m #"[ \t]+")))
          f (fn [i] (let [x (get w i)] (if (or (nil? x) (= x "")) "0" x)))]
      {:units (f 2) :allocs (f 4) :ns (f 6)})))

(defn ok-of "run.sh's hash ok: fail (rc not 0) · noref · yes · NO" [rc ref hash]
  (cond (not= rc 0) "fail" (nil? ref) "noref" (= ref hash) "yes" :else "NO"))

;; ── THE ROW ─────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- parse-int [s] (if (and (string? s) (re-find #"^-?[0-9]+$" s)) (parse-long s) 0))

(defn fixed
  "awk printf \"%.<d>f\" of a / u (u > 0; a, u integers): a / u rounded to d decimals, an exact half to even (glibc's
   rounding of an exactly representable tie; see the README for the one case it cannot see: a tie the double misses)"
  [a u d]
  (let [neg (< a 0) a (if neg (- a) a) sc (loop [i 0 s 1] (if (< i d) (recur (inc i) (* s 10)) s))
        num (* a sc) q (quot num u) r (- num (* q u))
        q (cond (> (* 2 r) u) (inc q) (< (* 2 r) u) q (odd? q) (inc q) :else q)
        ip (quot q sc) fp (rem q sc)
        fs (str fp) fs (str (apply str (repeat (- d (count fs)) "0")) fs)]
    (str (if (and neg (> q 0)) "-" "") ip (if (> d 0) (str "." fs) ""))))

(defn per-unit "run.sh apu / npu: x / units to d decimals, \"-\" when units is not above 0" [x units d]
  (let [u (parse-int units)] (if (> u 0) (fixed (parse-int x) u d) "-")))

(defn calm? "run.sh valid: load1 < 3 (awk's numeric reading of the field)" [load1]
  (let [m (re-find #"^[0-9]*\.?[0-9]*" (or load1 ""))]
    (and (some? m) (not= m "") (not= m ".") (< (parse-double m) 3.0))))

(def results-header
  "# builder\tdate_et\tprobe\tsize\tn\tswitches\tworkers\thash_ok\thash\tallocs\tunits\tallocs_per_unit\tns_per_unit\tload1\ttiming_valid\trc\n")

(defn row
  "one results.tsv line (with its newline): run.sh one's printf"
  [{:keys [builder date id sz n switches workers ok hash allocs units ns load1 rc]}]
  (str (str/join "\t" [builder date id sz n (str/replace (or switches "") " " ",") workers ok hash allocs units
                       (per-unit allocs units 2) (per-unit ns units 0) load1 (if (calm? load1) "yes" "no") rc])
       "\n"))

;; ── THE CLOCK: date '+%Y-%m-%d %I:%M:%S %p ET' under TZ=America/New_York ────────────────────────────────────────────

(defn- fdiv [a q] (let [r (quot a q)] (if (and (< a 0) (not= (* r q) a)) (dec r) r)))

(defn civil
  "[y m d] of the day `days` after 1970-01-01 (Howard Hinnant's civil_from_days)"
  [days]
  (let [z (+ days 719468) era (fdiv z 146097) doe (- z (* era 146097))
        yoe (quot (- (+ doe (quot doe 36524)) (quot doe 1460) (quot doe 146096)) 365)
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153) d (+ (- doy (quot (+ (* 153 mp) 2) 5)) 1) m (if (< mp 10) (+ mp 3) (- mp 9))]
    [(+ yoe (* era 400) (if (<= m 2) 1 0)) m d]))

(defn- days-from-civil [y m d]
  (let [y (if (<= m 2) (dec y) y)
        era (fdiv y 400) yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (if (> m 2) (- m 3) (+ m 9))) 2) 5) (dec d))
        doe (+ (* yoe 365) (quot yoe 4) (- 0 (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn- nth-sunday [y m k]
  (let [d1 (days-from-civil y m 1) w (- (+ d1 4) (* 7 (fdiv (+ d1 4) 7)))] (+ d1 (- 7 w) (if (= w 0) -7 0) (* 7 (dec k)))))

(defn stamp
  "harness.sh ts at UTC epoch milliseconds ms: `YYYY-MM-DD hh:mm:ss AM ET` (EDT from 2:00 the second Sunday of March
   to 2:00 the first Sunday of November)"
  [ms]
  (let [s (fdiv ms 1000)
        y (first (civil (fdiv s 86400)))
        on (+ (* (nth-sunday y 3 2) 86400) (* 7 3600))
        off (+ (* (nth-sunday y 11 1) 86400) (* 6 3600))
        loc (- s (* 3600 (if (and (>= s on) (< s off)) 4 5)))
        [yy mo dd] (civil (fdiv loc 86400))
        sod (- loc (* 86400 (fdiv loc 86400)))
        h (quot sod 3600) mi (quot (- sod (* h 3600)) 60) sec (- sod (* h 3600) (* mi 60))
        h12 (let [x (rem h 12)] (if (= x 0) 12 x))]
    (str yy "-" (two mo) "-" (two dd) " " (two h12) ":" (two mi) ":" (two sec) " " (if (< h 12) "AM" "PM") " ET")))

;; ── THE PROBE'S ARGUMENTS: harness.sh exec_probe's case ─────────────────────────────────────────────────────────────

(defn peer-mode "the loopback peer a mode needs: :sink (d2s, a2s) · :source (s2d) · nil" [mode]
  (cond (or (= mode "d2s") (= mode "a2s")) :sink (= mode "s2d") :source :else nil))

(defn socket-mode? "a mode whose probe runs on the bridge host (harness.sh's vs-term --bridge)" [mode]
  (some? (peer-mode mode)))

(defn probe-args
  "exec_probe's args for `mode`: in the input's file name (nil for none), out the output file's name (nil for none),
   port the peer's; nil for an unknown mode"
  [mode n in out port]
  (cond (= mode "run") [(str n)]
        (= mode "disk") [in]
        (= mode "d2d") [in out]
        (= mode "d2s") [in (str port)]
        (= mode "s2d") [(str port) out]
        (= mode "a2s") [(str n) (str port)]
        :else nil))

(defn out-name "exec_probe's output name for `mode` and tag: out-<tag>.txt (d2d, s2d) · sink-<tag>.txt (d2s, a2s) · nil" [mode tag]
  (cond (or (= mode "d2d") (= mode "s2d")) (str "out-" tag ".txt") (or (= mode "d2s") (= mode "a2s")) (str "sink-" tag ".txt") :else nil))

(defn lane-switch "run.sh lane_switch" [lane] (get {"sbv" "VS_SBV" "zh" "VS_ZH" "par" "VS_PAR"} lane))

(defn switch-sets
  "run.sh's switch sets for a manifest row: VS_F6=0, and with `lanes?` each of its lanes' switch at 0 and 1 where
   (known? switch); [sets skipped-switches]"
  [lanes lanes? known?]
  (if (not lanes?)
    [["VS_F6=0"] []]
    (reduce (fn [[sets skip] lane]
              (let [s (lane-switch lane)]
                (cond (nil? s) [sets skip]
                      (known? s) [(into sets [(str "VS_F6=0 " s "=0") (str "VS_F6=0 " s "=1")]) skip]
                      :else [sets (conj skip s)])))
            [["VS_F6=0"] []]
            (str/split (or lanes "") #","))))

(defn runs-at?
  "run.sh's worker filter: 1 worker always; more only for a probe in the par lane whose mode is run or disk"
  [workers lanes mode]
  (or (<= workers 1)
      (and (some (fn [l] (= l "par")) (str/split (or lanes "") #",")) (or (= mode "run") (= mode "disk")))))

(defn known-in?
  "run.sh known: does some line of `text` (scripts/mesh-fast, scripts/vs-wasm-leg) name switch `s` in a
   GUEST_SWITCHES= assignment (rg 'GUEST_SWITCHES=.*\\bS\\b')"
  [text s]
  (some? (re-find (re-pattern (str "GUEST_SWITCHES=.*\\b" s "\\b")) (or text ""))))

;; ── THE BOARD: lib/render.py ────────────────────────────────────────────────────────────────────────────────────────

(defn- dict-rows
  "render.py rows: the non-blank lines; the first (its `# ` stripped) names the fields; `#` lines after it dropped"
  [text]
  (let [ls (filter (fn [l] (not= (str/trim l) "")) (str/split-lines (or text "")))]
    (if (empty? ls)
      []
      (let [head (str/split (str/replace (first ls) #"^[# ]+" "") #"\t" -1)]
        (vec (for [l (rest ls) :when (not (str/starts-with? l "#"))]
               (zipmap head (str/split l #"\t" -1))))))))

(defn- cell [r]
  (if (nil? r)
    "—"
    (let [ok (get {"yes" "✓" "NO" "✗ hash" "fail" (str "✗ rc " (get r "rc")) "noref" "? noref"} (get r "hash_ok") (get r "hash_ok"))
          t (if (= (get r "timing_valid") "yes") (get r "ns_per_unit") (str "~" (get r "ns_per_unit")))]
      (str ok " " (get r "allocs_per_unit") " a/u, " t " ns/u"))))

(defn- distinct-in-order [xs] (reduce (fn [v x] (if (some (fn [y] (= x y)) v) v (conj v x))) [] xs))

(defn- b8 [b] (subs b 0 (min 8 (count b))))

(defn render
  "the SCOREBOARD.md text render.py writes from manifest.tsv's and results.tsv's texts"
  [manifest-text results-text]
  (let [man (dict-rows manifest-text) res (dict-rows results-text)
        builders (distinct-in-order (map (fn [r] (get r "builder")) res))
        k (fn [r] [(get r "builder") (get r "probe") (get r "size") (get r "switches") (get r "workers")])
        latest (reduce (fn [m r] (assoc m (k r) r)) {} res)
        order (distinct-in-order (map k res))
        cats (distinct-in-order (map (fn [m] (get m "category")) man))
        head ["# Vanilla shape museum: scoreboard" ""
              (str "Generated by `test/perf/museum/lib/render.py` from `results.tsv`; do not edit by hand. Catalog and method: "
                   "`test/perf/museum/README.md`.") ""
              (str "Each cell: hash vs the JVM reference (✓ equal), allocations per unit (a/u, load-independent), wall ns per "
                   "unit (ns/u). A `~` before ns/u means the run was not calm (load1 ≥ 3): informational, not a bar. "
                   "Medium size, vanilla switches (VS_ROW unset, VS_F6=0, lane switches unset), 1 worker.") ""]
        out (if (seq builders) (into head [(str "Builders, in the order first measured: " (str/join ", " (map (fn [b] (str "`" b "`")) builders))) ""]) head)
        out (reduce (fn [out c]
                      (-> out
                          (into [(str "## " c) "" (str "| probe | n | " (str/join " | " (map (fn [b] (str "`" (b8 b) "`")) builders)) " |")
                                 (str "| --- | --- | " (str/join " | " (map (fn [_] "---") builders)) " |")])
                          (into (for [m man :when (= (get m "category") c)]
                                  (str "| " (get m "id") " | " (get m "n_m") " | "
                                       (str/join " | " (map (fn [b] (cell (get latest [b (get m "id") "m" "VS_F6=0" "1"]))) builders)) " |")))
                          (conj "")))
                    out cats)
        vals (map (fn [kk] (get latest kk)) order)
        lane (filter (fn [r] (or (not= (get r "switches") "VS_F6=0") (not= (get r "workers") "1"))) vals)
        out (if (seq lane)
              (-> out
                  (into ["## Lane switches and workers" "" "| builder | probe | size | switches | workers | result |"
                         "| --- | --- | --- | --- | --- | --- |"])
                  (into (for [r (sort-by (fn [r] [(get r "builder") (get r "probe") (get r "size") (get r "switches") (get r "workers")]) lane)]
                          (str "| `" (b8 (get r "builder")) "` | " (get r "probe") " | " (get r "size") " | " (get r "switches") " | "
                               (get r "workers") " | " (cell r) " |")))
                  (conj ""))
              out)
        small (filter (fn [r] (and (= (get r "size") "s") (= (get r "switches") "VS_F6=0") (= (get r "workers") "1"))) vals)
        out (if (seq small)
              (let [bad (filter (fn [r] (not= (get r "hash_ok") "yes")) small)]
                (into out ["## Small size (correctness smoke)" ""
                           (str (count small) " small-size runs, " (- (count small) (count bad)) " with hash ✓."
                                (if (seq bad)
                                  (str " Not ✓: " (str/join ", " (map (fn [r] (str (get r "probe") "@" (b8 (get r "builder")) " (" (get r "hash_ok") ")")) bad)))
                                  ""))
                           ""]))
              out)]
    (str/join "\n" out)))
