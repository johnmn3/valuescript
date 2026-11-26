(ns binary-disk
  "The one binary encoding, end to end (docs/binary-native.md §7.1, item 11): a binary (B1) → a vs.eve-disk atom → its
   value → the flat chunk's bytes node → spit → slurp-bytes back, the scalar's bytes equal and the values = at every hop;
   the same domain then read by eve on the JVM (binary_disk_jvm.clj read), and the JVM's write read back here (mode
   read). Run under vs-eve-host: EVE_BASE names the domain, B1_OUT a preopened directory for the files, B1_MODE write or
   read. One line a fact; `ok` lines are the checks, and the program exits 1 when any fails."
  (:require [vs.eve-disk :as ed]))

(def base (System/getenv "EVE_BASE"))
(def out (System/getenv "B1_OUT"))
(def mode (System/getenv "B1_MODE"))

(def fails (atom 0))
(defn fact [k v] (println (str k " " v)))
(defn ok [k pass] (when-not pass (swap! fails inc)) (println (str "ok " k " " (if pass "PASS" "FAIL"))))

(defn ubytes [b] (mapv #(binary-ubyte b %) (range (count b))))
(defn hex [v] (apply str (map #(let [s "0123456789abcdef"] (str (subs s (quot % 16) (inc (quot % 16))) (subs s (mod % 16) (inc (mod % 16))))) v)))

(def payload (binary 1 0 255 195 40 128))
;; a binary of its pieces through `apply` (binary-native.md §7.2.2: walled past 3 pieces before core.vs's applyrest)
(defn bin-of [xs] (apply binary xs))
(def big (bin-of (map #(mod (* 7 %) 256) (range 200))))
(def jvm-payload [0 1 2 253 254 255 128 127])

;; eve's JVM (5fdfbb8, eve.bin), MEASURED 2026-11-24 5:44 PM ET (binary_disk_jvm.clj chunk, three runs, the same bytes):
;; (ch/bytes-of (ch/pack {:b payload})), 104 bytes; its MAP root (u32 @12 = 94) names the value node at u16 @96 = 86, the 8
;; bytes 28 06 01 00 ff c3 28 80. Bytes 32-35 are the root recipe's hasheq (chunk.cljc: [hasheq i32 @32][digest @36]):
;; 250 164 48 138 under eve.bin (a binary hashes by its content); the af8fd4e pin read 134 70 36 205 there, the rest equal.
;; This row compares the pin with a chunk built from the pin, so it cannot see a stale pin: the round trip's cmp of
;; b1-chunk.evs against the JVM's own chunk bytes (roundA-a) is the check that can.
(def jvm-chunk
  [69 86 83 49 1 0 2 0 104 0 0 0 94 0 0 0 1 0 1 0 72 0 0 0 79 0 0 0 0 0 0 0 250 164 48 138 24 46 82 77 96 30 153 164 97
   107 141 191 145 57 108 80 213 233 105 25 157 189 247 118 249 9 254 215 155 27 27 60 0 0 0 0 0 0 3 0 7 1 98 0 0 3 0
   1 0 0 40 6 1 0 255 195 40 128 33 0 86 0 0 0 0 0 0 0])

(defn u16 [v i] (+ (nth v i) (* 256 (nth v (inc i)))))
(defn u32 [v i] (+ (u16 v i) (* 65536 (u16 v (+ i 2)))))

(defn write-run []
  ;; hop 0: the scalar's bytes — eve's one encoding, [EE DB 28][len varint][bytes]
  (let [eb (ed/eve-bytes payload)]
    (fact "eve-bytes" (hex eb))
    (ok "eve-bytes = eve's JVM codec (eedb28060100ffc32880)" (= (hex eb) "eedb28060100ffc32880"))
    (ok "the run after the varint is the binary's bytes" (= (subvec eb 4) (ubytes payload)))
    (ok "empty binary: eedb2800" (= (hex (ed/eve-bytes (binary))) "eedb2800"))
    (ok "200 bytes: a two-byte varint, 205 bytes, = eve's JVM codec"
        (let [e (ed/eve-bytes big)] (and (= 205 (count e)) (= (subvec e 0 5) [238 219 40 200 1])
                                         (= (subvec e 5) (ubytes big)))))
    (ok "eve-value of the bytes = the binary" (let [v (ed/eve-value eb)] (and (binary? v) (= v payload))))
    (ok "eve-value of 0x28 from the JVM's 200-byte run = big" (= (ed/eve-value (ed/eve-bytes big)) big)))
  ;; hop 1: the atom — a map holding binaries, and a binary as the root itself
  (let [d (ed/join! base)
        a (ed/named-atom d "b1/bytes")
        r (ed/named-atom d "b1/root")]
    (ed/update! a (fn [_] {:b payload :big big :n 1}))
    (ed/reset-value! r payload)
    (let [v (ed/value a) rv (ed/value r) b (:b v)]
      (ok "atom: (:b value) is a binary, = payload" (and (binary? b) (= b payload)))
      (ok "atom: (:b value)'s bytes = payload's" (= (ubytes b) (ubytes payload)))
      (ok "atom: (:b value)'s eve bytes = payload's" (= (ed/eve-bytes b) (ed/eve-bytes payload)))
      (ok "atom: hash (:b value) = hash payload" (= (hash b) (hash payload)))
      (ok "atom: (:big value) = big" (= (:big v) big))
      (ok "atom: a binary root reads back = payload" (and (binary? rv) (= rv payload)))
      ;; hop 2: the flat chunk — the bytes node is the eve bytes less the magic; the rest of the chunk is the JVM's
      ;; (header, digest, tables, the MAP root), so the chunk built here equals eve's chunk/pack only if the node does
      (let [node (subvec (ed/eve-bytes b) 2)
            off 86
            chunk (bin-of (concat (subvec jvm-chunk 0 off) node (subvec jvm-chunk (+ off (count node)))))]
        (fact "node" (hex node))
        (ok "chunk: the node = eve's JVM chunk's bytes node (28060100ffc32880)" (= (hex node) "28060100ffc32880"))
        (ok "chunk: = eve's JVM chunk/pack of {:b payload}, byte for byte" (= (ubytes chunk) jvm-chunk))
        ;; hop 3: the file — spit verbatim, slurp-bytes back
        (spit (str out "/b1-chunk.evs") chunk)
        (spit (str out "/b1-scalar.bin") b)
        (let [back (slurp-bytes (str out "/b1-chunk.evs"))
              bu (ubytes back)
              root (u32 bu 12)
              voff (u16 bu (+ root 2))
              vn (+ 2 (nth bu (inc voff)))
              v2 (ed/eve-value (into [238 219] (subvec bu voff (+ voff vn))))
              sback (slurp-bytes (str out "/b1-scalar.bin"))]
          (ok "file: the chunk slurped back is a binary, = the chunk" (and (binary? back) (= back chunk)))
          (ok "file: the chunk's MAP root names the node at 86" (= voff off))
          (ok "file: the node read from the slurped chunk is the binary, = payload" (and (binary? v2) (= v2 payload)))
          (ok "file: the scalar file slurped back = payload" (and (binary? sback) (= sback payload))))))
    (ed/close! d)))

(defn read-run []
  (let [d (ed/join! base)
        j (ed/value (ed/named-atom d "b1/jvm"))
        jb (:j j)]
    (fact "jvm-j" (when (binary? jb) (hex (ubytes jb))))
    (ok "the JVM's byte[] reads back here as a binary" (binary? jb))
    (ok "its bytes = the JVM's (000102fdfeff807f)" (and (binary? jb) (= (ubytes jb) jvm-payload)))
    (ok "the JVM read VS's binary root as eve's binary (eve.bin)" (= true (:root-was-bin j)))
    (ok "VS's own atom still = payload after the JVM's write" (= (:b (ed/value (ed/named-atom d "b1/bytes"))) payload))
    (ed/close! d)))

(if (= mode "read") (read-run) (write-run))
(fact "fails" @fails)
(when (pos? @fails) (System/exit 1))
