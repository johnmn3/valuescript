(ns vs.base.net.graft
  "vs.base.net.graft (was vs.net.graft; the base — a program names vs.net.graft, the facade over eve.net.graft that keeps these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L8) — vs.net.graft — P7 (eve's doc/network-atoms/IMPL-PLAN.md §4.5, §9 A10): SwapGraft V3 and the read Bloom. A swap!'s
   graft names what it changed: the old and new root keys, the branch keys (the new tree's blobs), the blobs it
   uploaded and the keys it retired. It is uploaded under its SHA-256 and sent as graft_sha on cas-root; the broker
   stores it with the root and echoes the winner's on a 409. A loser whose READS (the Bloom the kernel marked while its
   f ran: program_runtime.vs rt-read-tracking!, eve.vs _rb_note) are disjoint from the winner's branch ∪ retired keys
   read nothing the winner changed — it retries at once instead of backing off (the retry runs f again: a Bloom false
   positive only costs a backoff, never a lost write).

   THE WIRE (WIRE.md §7; 0621c9989:src/vs/eve/graft.js, the format verbatim): `GRFT` V3, all little-endian —
   [0-3] magic u32 0x47524654 · [4] version u8 3 · [5] flags u8 0 · [6-9] epoch u32 · [10-17] timestamp u64 (lo u32,
   hi u32) · [18-23] 6 reserved zero · [24-55] old root SHA · [56-87] new root SHA · [88-91] branches u32 · [92-95]
   blobs u32 · [96-99] retired u32 · then the three SHA lists, 32 bytes each. Fixed prefix 100 bytes.

   THE BLOOM (0621c9989:src/vs/eve/bloom.js): 4,096 bits as 512 bytes (128 u32 words, little-endian); a SHA's four
   positions are the u32 LE at its bytes 0..15, each mod 4,096; bit h is bit h & 31 of word h >> 5." {:vs/lang true}
  (:require [vs.base.bin :as bytes]))   ; the binary (U1b: was vs.base.net.bytes, byte strings)

(def MAGIC 0x47524654)
(def VERSION 3)
(def PREFIX 100)
(def BLOOM-BITS 4096)
(def BLOOM-BYTES 512)

;; ── the codec ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- sha-bytes [h]
  (cond (nil? h) (bytes/of-ints (repeat 32 0))
        (= 64 (count h)) (bytes/unhex h)
        :else (throw (ex-info (str "graft: a SHA is 64 hex digits, not " (pr-str h)) {:sha h}))))

(defn encode
  "the GRFT V3 bytes (a binary) of {:old-root :new-root (64 hex) :epoch :timestamp-ms :branch [hex…] :blobs
   [hex…] :retired [hex…]}"
  [{:keys [old-root new-root epoch timestamp-ms branch blobs retired]}]
  (let [ts (long (or timestamp-ms 0))   ; a whole count of ms: a double (a host clock) taken as its long
        branch (vec branch) blobs (vec blobs) retired (vec retired)]
    (bytes/join (-> [(bytes/u32le MAGIC) (bytes/u8 VERSION) (bytes/u8 0) (bytes/u32le (long (or epoch 0)))
                     (bytes/u32le (mod ts 4294967296)) (bytes/u32le (quot ts 4294967296)) (bytes/of-ints (repeat 6 0))
                     (sha-bytes old-root) (sha-bytes new-root)
                     (bytes/u32le (count branch)) (bytes/u32le (count blobs)) (bytes/u32le (count retired))]
                    (into (map sha-bytes branch))
                    (into (map sha-bytes blobs))
                    (into (map sha-bytes retired))))))

(defn decode
  "{:version :flags :epoch :timestamp :old-root :new-root :branch :blobs :retired} (SHAs as 64 hex) of GRFT V3 bytes;
   throws on a short input, a bad magic, another version or short SHA lists. b: a binary (a byte string is taken)"
  [b]
  (let [b (bytes/bin b)
        n (bytes/len b)]
    (when (< n PREFIX) (throw (ex-info (str "graftV3: truncated input (" n " < " PREFIX ")") {:len n})))
    (when (not= MAGIC (bytes/read-u32le b 0)) (throw (ex-info "graftV3: bad magic" {:magic (bytes/read-u32le b 0)})))
    (when (not= VERSION (bytes/at b 4)) (throw (ex-info (str "graftV3: expected version " VERSION ", got " (bytes/at b 4)) {})))
    (let [nb (bytes/read-u32le b 88) nl (bytes/read-u32le b 92) nr (bytes/read-u32le b 96)
          need (+ PREFIX (* 32 (+ nb nl nr)))
          sha (fn [o] (bytes/hex-at b o 32))   ; read in place, not a slice joined byte by byte (U1b)
          shas (fn [from k] (mapv (fn [i] (sha (+ from (* 32 i)))) (range k)))]
      (when (< n need) (throw (ex-info (str "graftV3: short SHA lists (" n " < " need ")") {:len n :need need})))
      {:version VERSION :flags (bytes/at b 5) :epoch (bytes/read-u32le b 6)
       :timestamp (+ (bytes/read-u32le b 10) (* 4294967296 (bytes/read-u32le b 14)))
       :old-root (sha 24) :new-root (sha 56)
       :branch (shas PREFIX nb)
       :blobs (shas (+ PREFIX (* 32 nb)) nl)
       :retired (shas (+ PREFIX (* 32 (+ nb nl))) nr)})))

;; ── the Bloom ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- positions [sha-hex]
  (let [s (bytes/unhex sha-hex)]
    (mapv (fn [i] (mod (bytes/read-u32le s (* 4 i)) BLOOM-BITS)) (range 4))))

(defn bloom
  "a 512-byte Bloom with the SHAs (64 hex) added"
  [shas]
  (let [on (set (mapcat positions shas))]
    (bytes/of-ints (mapv (fn [byte-i] (reduce (fn [acc bit] (if (contains? on (+ (* 8 byte-i) bit)) (bit-or acc (bit-shift-left 1 bit)) acc))
                                             0 (range 8)))
                         (range BLOOM-BYTES)))))

(defn might-contain?
  "may the 512-byte Bloom b (a binary; the kernel's byte string is taken) hold the SHA (64 hex) — every one of its
   four bits set"
  [b sha-hex]
  (let [b (bytes/bin b)]
   (every? (fn [h] (not (zero? (bit-and (bytes/at b (quot h 8)) (bit-shift-left 1 (mod h 8)))))) (positions sha-hex))))

(defn possible?
  "graftPossibleV3: true when the loser's read Bloom (nil: no reads recorded) holds none of the winner's branch and
   retired keys — the loser read nothing the winner changed"
  [reads winner]
  (or (nil? reads)
      (not (some (fn [k] (might-contain? reads k)) (concat (:branch winner) (:retired winner))))))

;; ── tracking a swap's reads ──────────────────────────────────────────────────────────────────────────────────────
(defn tracking
  "calls (thunk) with this thread's read Bloom installed: [its value, the Bloom's 512 bytes (a binary)]. Every kernel map lookup
   while it runs marks the node it ended in (eve.vs _rb_note); the Bloom is uninstalled when it returns or throws"
  [thunk]
  (vs.core/rt-read-tracking! true)
  (let [v (try (thunk) (catch Exception e (vs.core/rt-read-tracking! false) (throw e)))]
    [v (bytes/bin (vs.core/rt-read-tracking! false))]))   ; the Bloom as a binary, as every other answer here
