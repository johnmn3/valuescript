(ns vs.toolchain.build-jar
  "vs.toolchain.build-jar — Wave 7 PREP (item 12; IMPL-PLAN §3.7, §3.2): pack a
   vs_wasm_jar whose META-INF/vs/caps.edn is written from the lockfile's proven
   :caps (W4-D's output shape: {label {sister #{…}}}). A missing lockfile, a
   missing label in :caps, or a requested leg with no proven set is a hard
   error. The zip is STORE-only, entries sorted by name, DOS time/date 0, no
   extra fields or comment — two packs of the same inputs are byte-identical."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.sha256 :as sha]))

(b/init-bytes!)

(defn- fail [type msg data]
  (throw (ex-info msg (assoc data :type type))))

;; ── CRC-32 (ZIP / IEEE 802.3: poly 0xEDB88320, init and xorout 0xFFFFFFFF) ──

(def ^:private crc-table
  (let [a (make-array 256)]
    (dotimes [n 256]
      (aset a n
            (loop [c n k 0]
              (if (= k 8)
                (bit-and c 4294967295)
                (recur (if (= (bit-and c 1) 1)
                         (bit-xor 3988292384 (unsigned-bit-shift-right c 1))
                         (unsigned-bit-shift-right c 1))
                       (inc k))))))
    a))

(defn- as-u32
  "v forced into [0, 2^32). JS/VS bit-and is signed i32, so a high-bit CRC would
   otherwise stay negative."
  [v]
  (let [n (bit-and v 4294967295)]
    (if (neg? n) (+ n 4294967296) n)))

(defn crc32
  "CRC-32 of the bytes of s, as an unsigned 32-bit value in [0, 2^32)."
  [s]
  (let [n (count s)]
    (loop [i 0 c 4294967295]
      (if (= i n)
        (as-u32 (bit-xor c 4294967295))
        (let [idx (bit-and (bit-xor c (.charCodeAt s i)) 255)
              c (bit-xor (unsigned-bit-shift-right c 8) (aget crc-table idx))]
          (recur (inc i) (as-u32 c)))))))

(defn- u16-bytes [v]
  (b/bytes-of-ints [(bit-and v 255) (bit-and (unsigned-bit-shift-right v 8) 255)]))

(defn- u32-bytes [v]
  (let [v (as-u32 v)]
    (b/bytes-of-ints [(bit-and v 255)
                      (bit-and (unsigned-bit-shift-right v 8) 255)
                      (bit-and (unsigned-bit-shift-right v 16) 255)
                      (bit-and (unsigned-bit-shift-right v 24) 255)])))

;; ── lockfile proven :caps → the jar's caps.edn ────────────────────────────────

(defn proven-caps
  "The lockfile's proven :caps for label, as {sister #{…}}. `legs` is the seq of
   sister keywords being packed (empty means every sister already on the entry).
   Hard errors: :build-jar/missing-lock, :build-jar/missing-lock-entry,
   :build-jar/unproven-lock-entry."
  [lock label legs]
  (when (nil? lock)
    (fail :build-jar/missing-lock
          (str "missing lockfile: no bazel.lock.edn to read proven :caps for " label)
          {:label label}))
  (let [all (:caps lock)]
    (when (nil? all)
      (fail :build-jar/missing-lock
            (str "missing lockfile :caps: bazel.lock.edn carries no proven sets for " label)
            {:label label}))
    (let [row (get all label)]
      (when (nil? row)
        (fail :build-jar/missing-lock-entry
              (str "missing lockfile entry: " label " has no proven :caps in bazel.lock.edn")
              {:label label}))
      (when-not (map? row)
        (fail :build-jar/unproven-lock-entry
              (str "unproven lockfile entry: " label " :caps is not a per-leg map")
              {:label label :caps row}))
      (let [need (if (seq legs) legs (keys row))]
        (doseq [leg need]
          (let [s (get row leg)]
            (when (nil? s)
              (fail :build-jar/unproven-lock-entry
                    (str "unproven lockfile entry: " label " leg " leg
                         " has no proven :caps in bazel.lock.edn")
                    {:label label :leg leg}))
            (when-not (set? s)
              (fail :build-jar/unproven-lock-entry
                    (str "unproven lockfile entry: " label " leg " leg
                         " proven :caps is not a set")
                    {:label label :leg leg :caps s}))))
        (if (seq legs)
          (into {} (map (fn [leg] [leg (get row leg)]) need))
          row)))))

(defn caps-manifest
  "§3.7 META-INF/vs/caps.edn data for label. :caps is exactly the lockfile's
   proven set map for that label (W4-D shape). :namespaces is the unit ns with
   per-leg {:proven #{…}}. :aggregate-world is the union of those sets."
  [label ns-name proven]
  {:vs/manifest 1
   :label label
   :caps proven
   :namespaces {(str ns-name) (into {} (map (fn [leg] [leg {:proven (get proven leg)}]) (keys proven)))}
   :aggregate-world (reduce (fn [a s] (into a s)) #{} (vals proven))
   :analyzers {:layer1 nil :layer2 nil}})

(defn caps-bytes
  "Canonical EDN bytes of a caps.edn manifest, newline-terminated (same printer
   as bazel.lock.edn)."
  [manifest]
  (str (model/render-edn manifest) "\n"))

(defn leg-entry-name
  "jar path for a packed leg: <sister>/<ns>.<sister>.leg (the vsjar/lpyjar
   layout Wave 7 zips without re-layout, flattened into one jar per target)."
  [leg ns-name]
  (str (name leg) "/" ns-name "." (name leg) ".leg"))

;; ── THE CRC CACHE (image-runner-REPORT §11 unit 11) ──────────────────────────
;; A pack's CRC-32 of every entry is most of a large pack's time (the records tree's freeze: 72.7 s of 77.3 s,
;; REPORT §7). An entry may bring its CRC: {:name :bytes :sha :crc}. Its record line — `<name> <sha> crc32:<8 hex>`,
;; one per entry, written beside a pack (crc-lines) — carries the CRC beside the sha of the bytes it was computed
;; from, so the next pack reuses it for an entry whose sha is unchanged (with-cached-crcs) and computes only the rest.
;; The sha is the caller's claim about the bytes (a clean checkout's `git ls-files -s` blob id); the packer does not
;; recompute it — that would cost more than the CRC it saves. A cached CRC equals the computed one, so the jar's bytes
;; are the uncached pack's.

(defn entry-crc
  "the CRC-32 an entry's headers carry: its :crc when it brings one (cached), else computed from its :bytes"
  [e]
  (let [c (:crc e)]
    (if (nil? c) (crc32 (or (:bytes e) "")) c)))

(defn- hex8 [v]
  (loop [k 0 v (as-u32 v) out ""]
    (if (= k 8)
      out
      (let [d (mod v 16)]
        (recur (inc k) (quot v 16) (str (subs "0123456789abcdef" d (inc d)) out))))))

(defn- hex-value
  "the unsigned value of a hex text, nil when any character is not a hex digit"
  [s]
  (loop [i 0 v 0]
    (if (= i (count s))
      v
      (let [c (.charCodeAt s i)
            d (cond (and (>= c 48) (<= c 57)) (- c 48)
                    (and (>= c 97) (<= c 102)) (- c 87)
                    (and (>= c 65) (<= c 70)) (- c 55)
                    :else -1)]
        (when (>= d 0) (recur (inc i) (+ (* v 16) d)))))))

(defn crc-line
  "an entry's record line: `<name> <sha> crc32:<8 lowercase hex>`"
  [name sha crc]
  (str name " " sha " crc32:" (hex8 crc)))

(defn crc-lines
  "the record lines of the entries that carry a :sha, sorted by name, newline-terminated (\"\" for none)"
  [entries]
  (apply str (map (fn [e] (str (crc-line (:name e) (:sha e) (entry-crc e)) "\n"))
                  (sort-by :name (filter :sha entries)))))

(defn read-crc-lines
  "name -> {:sha s :crc n} from record lines; a line that is not `<name> <sha> crc32:<8 hex>` is skipped"
  [text]
  (reduce (fn [m l]
            (let [w (vec (remove #(= % "") (str/split l #" ")))
                  c (when (= 3 (count w)) (nth w 2))
                  v (when (and c (= 14 (count c)) (str/starts-with? c "crc32:")) (hex-value (subs c 6)))]
              (if (nil? v) m (assoc m (nth w 0) {:sha (nth w 1) :crc v}))))
          {} (str/split-lines (or text ""))))

(defn with-cached-crcs
  "entries, each given the :crc its cached record line names when the line's sha is the entry's :sha; an entry with
   no :sha, no line, or another sha is left to be computed at pack"
  [entries cache]
  (mapv (fn [e]
          (let [hit (get cache (:name e))]
            (if (and hit (:sha e) (nil? (:crc e)) (= (:sha hit) (:sha e))) (assoc e :crc (:crc hit)) e)))
        entries))

;; ── STORE zip (deterministic) ─────────────────────────────────────────────────

(defn- local-header [name crc size]
  (b/join-bytes [(u32-bytes 67324752) (u16-bytes 20) (u16-bytes 0) (u16-bytes 0)
                 (u16-bytes 0) (u16-bytes 0) (u32-bytes crc) (u32-bytes size)
                 (u32-bytes size) (u16-bytes (count name)) (u16-bytes 0) name]))

(defn- central-header [name crc size off]
  (b/join-bytes [(u32-bytes 33639248) (u16-bytes 20) (u16-bytes 20)
                 (u16-bytes 0) (u16-bytes 0) (u16-bytes 0) (u16-bytes 0)
                 (u32-bytes crc) (u32-bytes size) (u32-bytes size)
                 (u16-bytes (count name)) (u16-bytes 0) (u16-bytes 0)
                 (u16-bytes 0) (u16-bytes 0) (u32-bytes 0) (u32-bytes off) name]))

(defn- eocd [n cd-size cd-off]
  (b/join-bytes [(u32-bytes 101010256) (u16-bytes 0) (u16-bytes 0)
                 (u16-bytes n) (u16-bytes n) (u32-bytes cd-size)
                 (u32-bytes cd-off) (u16-bytes 0)]))

(defn zip-store
  "A STORE-method zip of entries ({:name :bytes}), names unique, sorted by
   name, DOS time/date 0, no extra field or comment."
  [entries]
  (let [sorted (vec (sort-by :name entries))]
    (loop [i 0 locals [] centrals [] off 0]
      (if (= i (count sorted))
        (let [cd (b/join-bytes centrals)]
          (b/join-bytes (concat locals [cd (eocd (count locals) (count cd) off)])))
        (let [e (nth sorted i)
              nam (:name e)
              bs (or (:bytes e) "")
              crc (entry-crc e)
              size (count bs)
              rec (b/join-bytes [(local-header nam crc size) bs])]
          (recur (inc i)
                 (conj locals rec)
                 (conj centrals (central-header nam crc size off))
                 (+ off (count rec))))))))

(defn- u64-bytes [v] (b/join-bytes [(u32-bytes v) (u32-bytes 0)]))

(defn zip64-store
  "zip-store's STORE zip with ZIP64 end records (APPNOTE 4.3.14/4.3.15), for more than a classic zip's 65,535
   entries (the records tree's frozen image: 110,905); central rows say version 45, sizes and offsets stay 32-bit
   (under 4 GiB). Byte for byte the image-runner spike's pack-tree jar (docs/image-runner/image_jar.vs)."
  [entries]
  (let [sorted (vec (sort-by :name entries))]
    (loop [i 0 locals [] centrals [] off 0]
      (if (= i (count sorted))
        (let [cd (b/join-bytes centrals) n (count locals) z64-off (+ off (count cd))]
          (b/join-bytes (concat locals
                                [cd
                                 (u32-bytes 101075792) (u64-bytes 44) (u16-bytes 45) (u16-bytes 45) (u32-bytes 0)
                                 (u32-bytes 0) (u64-bytes n) (u64-bytes n) (u64-bytes (count cd)) (u64-bytes off)
                                 (u32-bytes 117853008) (u32-bytes 0) (u64-bytes z64-off) (u32-bytes 1)
                                 (u32-bytes 101010256) (u16-bytes 0) (u16-bytes 0) (u16-bytes 65535) (u16-bytes 65535)
                                 (u32-bytes (count cd)) (u32-bytes off) (u16-bytes 0)])))
        (let [e (nth sorted i)
              nam (:name e)
              bs (or (:bytes e) "")
              crc (entry-crc e)
              size (count bs)
              rec (b/join-bytes [(local-header nam crc size) bs])]
          (recur (inc i)
                 (conj locals rec)
                 (conj centrals (b/join-bytes [(u32-bytes 33639248) (u16-bytes 45) (u16-bytes 20) (u16-bytes 0)
                                               (u16-bytes 0) (u16-bytes 0) (u16-bytes 0) (u32-bytes crc)
                                               (u32-bytes size) (u32-bytes size) (u16-bytes (count nam))
                                               (u16-bytes 0) (u16-bytes 0) (u16-bytes 0) (u16-bytes 0)
                                               (u32-bytes 0) (u32-bytes off) nam]))
                 (+ off (count rec))))))))

(defn pack-jar
  "Bytes of the vs_wasm_jar for label: META-INF/vs/caps.edn from lock :caps,
   plus one entry per `legs` map {sister byte-string}. `ns-name` is the unit
   namespace (used in entry paths and the :namespaces field)."
  [lock label ns-name legs]
  (let [proven (proven-caps lock label (keys legs))
        caps (caps-bytes (caps-manifest label ns-name proven))
        body (mapv (fn [leg] {:name (leg-entry-name leg ns-name)
                             :bytes (or (get legs leg) "")})
                   (keys legs))]
    (zip-store (cons {:name "META-INF/vs/caps.edn" :bytes caps} body))))

(defn jar-digest
  "sha256 hex of jar bytes"
  [jar]
  (sha/hex jar))

;; ── reader (tests, and later build-model/read-jar-manifest) ───────────────────

(defn- fail-zip [msg]
  (fail :build-jar/bad-zip msg {}))

(defn jar-entries
  "name → bytes, by walking the central directory of a STORE zip. Refuses a
   non-STORE entry or a truncated image."
  [jar]
  (let [n (count jar)]
    (when (< n 22) (fail-zip "jar is shorter than an EOCD"))
    (when (not= (b/u32-at jar (- n 22)) 101010256)
      (fail-zip "jar has no EOCD at the last 22 bytes (comment must be empty)"))
    ;; EOCD is the last 22 bytes (comment length 0): sig, disk, disk-of-cd,
    ;; entries-this-disk (n-14), total entries (n-12), cd-size (n-10), cd-off (n-6).
    (let [nents (b/u16-at jar (- n 12))
          cd-size (b/u32-at jar (- n 10))
          cd-off (b/u32-at jar (- n 6))]
      (when (not= nents (b/u16-at jar (- n 14)))
        (fail-zip "jar EOCD entry counts disagree"))
      (when (> (+ cd-off cd-size) n) (fail-zip "jar central directory overruns the file"))
      (loop [i 0 p cd-off out {}]
        (if (= i nents)
          out
          (do
            (when (not= (b/u32-at jar p) 33639248)
              (fail-zip (str "bad central-directory signature at " p)))
            (let [method (b/u16-at jar (+ p 10))
                  size (b/u32-at jar (+ p 20))
                  nl (b/u16-at jar (+ p 28))
                  xl (b/u16-at jar (+ p 30))
                  cl (b/u16-at jar (+ p 32))
                  off (b/u32-at jar (+ p 42))
                  nam (subs jar (+ p 46) (+ p 46 nl))]
              (when (not= method 0)
                (fail-zip (str "jar entry " nam " is not STORE (method " method ")")))
              (when (not= (b/u32-at jar off) 67324752)
                (fail-zip (str "bad local-header signature for " nam)))
              (let [lnl (b/u16-at jar (+ off 26))
                    lxl (b/u16-at jar (+ off 28))
                    data-off (+ off 30 lnl lxl)
                    bs (subs jar data-off (+ data-off size))]
                (recur (inc i) (+ p 46 nl xl cl) (assoc out nam bs))))))))))

(defn jar-caps
  "The parsed META-INF/vs/caps.edn map from jar bytes."
  [jar]
  (let [ents (jar-entries jar)
        text (get ents "META-INF/vs/caps.edn")]
    (when (nil? text)
      (fail :build-jar/missing-caps "jar has no META-INF/vs/caps.edn" {:names (vec (sort (keys ents)))}))
    (read-string text)))
