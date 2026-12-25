(ns eve-wire-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.bin :as bin]   ; the base64 section below tests vs.base.bin's (U4: was vs.base.net.bytes's)
            [vs.base.wire :as w]))

;; vs.net.eve-wire held to eve's own bytes. Every expected vector below is eve.codec/value->eve-bytes of the same value
;; (eve's adapters/codec/byte-array/src/eve/codec.cljc), MEASURED with babashka over eve's :bb classpath (eve/hosts.edn)
;; on 2026-10-24 ET at `extcid-v3-B2` (ExtCID v3 Phase B): encode must write those bytes, decode must
;; read them back to the value.

(def ^:private golden
  [[nil []]
   [true [238 219 2]]
   [false [238 219 1]]
   [5 [238 219 3 5 0 0 0]]
   [-7 [238 219 3 249 255 255 255]]
   [2147483647 [238 219 3 255 255 255 127]]
   [2147483648 [238 219 15 0 0 0 128 0 0 0 0]]
   [-4294967296123 [238 219 15 133 255 255 255 23 252 255 255]]
   ["hi" [238 219 5 2 104 105]]
   ["héllo" [238 219 5 6 104 195 169 108 108 111]]
   [:admin [238 219 7 5 97 100 109 105 110]]
   [:eve/coop [238 219 9 3 101 118 101 4 99 111 111 112]]
   [[1 "a" nil] [238 219 239 3 0 0 0 7 0 0 0 238 219 3 1 0 0 0 5 0 0 0 238 219 5 1 97 0 0 0 0]]
   [{"b" 2 "a" 1} [238 219 237 2 0 0 0 5 0 0 0 238 219 5 1 97 7 0 0 0 238 219 3 1 0 0 0 5 0 0 0 238 219 5 1 98 7 0 0 0
                   238 219 3 2 0 0 0]]
   [#{3 1 2} [238 219 238 3 0 0 0 7 0 0 0 238 219 3 1 0 0 0 7 0 0 0 238 219 3 2 0 0 0 7 0 0 0 238 219 3 3 0 0 0]]
   [{"status" "ok" "root_key" nil "pages" {"0011" "QUJD"} "n" [1 2]}
    [238 219 237 4 0 0 0 5 0 0 0 238 219 5 1 110 29 0 0 0 238 219 239 2 0 0 0 7 0 0 0 238 219 3 1 0 0 0 7 0 0 0 238
     219 3 2 0 0 0 9 0 0 0 238 219 5 5 112 97 103 101 115 31 0 0 0 238 219 237 1 0 0 0 8 0 0 0 238 219 5 4 48 48 49 49
     8 0 0 0 238 219 5 4 81 85 74 68 10 0 0 0 238 219 5 6 115 116 97 116 117 115 6 0 0 0 238 219 5 2 111 107 12 0 0 0
     238 219 5 8 114 111 111 116 95 107 101 121 0 0 0 0]]
   [{"claim" {"kind" "named" "sig" "ab"}}
    [238 219 237 1 0 0 0 9 0 0 0 238 219 5 5 99 108 97 105 109 53 0 0 0 238 219 237 2 0 0 0 7 0 0 0 238 219 5 3 115
     105 103 6 0 0 0 238 219 5 2 97 98 8 0 0 0 238 219 5 4 107 105 110 100 9 0 0 0 238 219 5 5 110 97 109 101 100]]])

(deftest encode-writes-eve-bytes
  (doseq [[v want] golden]
    (testing (pr-str v)
      (is (= want (bin/ints (w/encode v)))))))

(deftest decode-reads-eve-bytes
  (doseq [[v want] golden]
    (testing (pr-str v)
      (is (= v (w/decode (bin/of-ints want)))))))

(deftest a-long-string-takes-the-u32-form
  ;; eve.codec: (value->eve-bytes (apply str (repeat 300 "x"))) begins [238 219 6 44 1 0 0] and is 307 bytes long
  (let [s (apply str (repeat 300 "x")) e (w/encode s)]
    (is (= [238 219 6 44 1 0 0] (subvec (bin/ints e) 0 7)))
    (is (= 307 (bin/len e)))
    (is (= s (w/decode e)))))

(deftest binary-strings-round-trip
  ;; a byte string carries any bytes (a page's base64, a digest's raw bytes): its length is its bytes
  (let [raw (bin/of-ints [0 1 2 254 255 238 219 7])
        m {"raw" raw "page" (apply str (repeat 70000 "A"))}
        back (w/decode (w/encode m))]
    (is (= [0 1 2 254 255 238 219 7] (bin/ints (get back "raw"))))
    (is (= 70000 (bin/len (get back "page"))))))

(deftest refusals
  (is (thrown? Exception (w/decode (bin/of-ints [1 2 3]))))
  (is (thrown? Exception (w/decode (bin/of-ints [238 219 5 9 104 105]))))
  (is (thrown? Exception (w/decode (bin/of-ints [238 219 3 5 0 0 0 9]))))
  (is (thrown? Exception (w/encode 1.5))))

;; ── base64 on the kernel rows (B0 2:10 PM ET; vs.base.bin's since U4): the text byte for byte the per-character codec's
;; The per-character codec this replaced, kept here as the reference the rows are held to (it faulted past 4-5 MiB).
(def ^:private B64 "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
(def ^:private B64V (merge (zipmap (map (fn [i] (.charCodeAt B64 i)) (range 64)) (range 64)) {45 62 95 63}))

(defn- ref-b64 [s]
  (let [n (bin/len s)]
    (apply str (map (fn [i]
                      (let [r (- n i) b0 (bin/at s i) b1 (if (> r 1) (bin/at s (+ i 1)) 0) b2 (if (> r 2) (bin/at s (+ i 2)) 0)]
                        (str (.charAt B64 (bit-shift-right b0 2))
                             (.charAt B64 (bit-or (bit-shift-left (bit-and b0 3) 4) (bit-shift-right b1 4)))
                             (if (> r 1) (.charAt B64 (bit-or (bit-shift-left (bit-and b1 15) 2) (bit-shift-right b2 6))) "=")
                             (if (> r 2) (.charAt B64 (bit-and b2 63)) "="))))
                    (range 0 n 3)))))

(defn- ref-unb64 [t]
  (let [s (if (nil? t) "" t) n (.-length s)]
    (loop [i 0 acc 0 bits 0 out []]
      (if (>= i n)
        (bin/of-ints out)
        (let [v (get B64V (.charCodeAt s i))]
          (cond (nil? v) (recur (inc i) acc bits out)
                (>= (+ bits 6) 8) (let [a (bit-or (bit-shift-left acc 6) v) b (- (+ bits 6) 8)]
                                    (recur (inc i) (bit-and a (dec (bit-shift-left 1 b))) b
                                           (conj out (bit-and (bit-shift-right a b) 255))))
                :else (recur (inc i) (bit-or (bit-shift-left acc 6) v) (+ bits 6) out)))))))

(deftest base64-on-the-kernel-rows
  (testing "RFC 4648 §10's vectors"
    (doseq [[plain text] [["" ""] ["f" "Zg=="] ["fo" "Zm8="] ["foo" "Zm9v"] ["foob" "Zm9vYg=="] ["fooba" "Zm9vYmE="]
                          ["foobar" "Zm9vYmFy"]]]
      (is (= text (bin/to-b64 plain)) plain)
      (is (= (bin/bin plain) (bin/from-b64 text)) text)))
  (let [all (bin/of-ints (range 256))]
    (testing "the text is the per-character codec's: a ':' or 0x01 lead byte, one byte, 0..255, a long run"
      (doseq [x [(bin/of-ints [58 1 2]) (bin/of-ints [1 255 0]) (bin/of-ints [255]) all
                 (bin/join (vec (repeat 300 all)))]]
        (is (= (ref-b64 x) (bin/to-b64 x)) (str (bin/len x) " bytes"))
        (is (= x (bin/from-b64 (bin/to-b64 x))) (str (bin/len x) " bytes back")))))
  (testing "decode reads as the per-character codec did: the URL alphabet, whitespace, no padding, a skipped
            character, '=' inside, nil"
    (doseq [t ["-_8=" "+/8=" "Zm9v\nYmFy" "Zm9vYg" "Zm9v*YmFy" "Zg==Zg==" "Zm9vYmFy\n" " Zm9v YmFy " nil]]
      (is (= (ref-unb64 t) (bin/from-b64 t)) (pr-str t))))
  (testing "a 5 MiB binary round-trips (the size that faulted)"
    (let [piece (bin/join (vec (repeat 20 (bin/of-ints (range 256)))))
          big (loop [s piece k 0] (if (= k 10) s (recur (bin/join [s s]) (inc k))))
          t (bin/to-b64 big)]
      (is (= 5242880 (bin/len big)))
      (is (= 6990508 (.-length t)))
      (is (= (ref-b64 (bin/slice big 0 6144)) (vs.core/rt-ssub t 0 8192)) "its text starts as the codec's")
      (is (= big (bin/from-b64 t)) "decoded: the same bytes")
      (is (= big (bin/from-b64 (str t "\n"))) "a trailing newline is skipped"))))

;; ── one copy (B0 5:27 PM ET): the encoder that joined pieces in a balanced tree, kept as the reference the one-copy
;; encoder is held to byte for byte, and a 64 MB pages map (run 7's /deref trapped past ~35.7 MB) ──────────────────────
(defn- ref-head [tag] (bin/of-ints [238 219 tag]))
(defn- ref-sized [t s] (let [n (bin/len s)] (if (<= n 255) (bin/join [(bin/of-ints [238 219 t n]) s])
                                                (bin/join [(ref-head (inc t)) (bin/u32le n) s]))))
(defn- ref-cmp [x y] (let [n (min (bin/len x) (bin/len y))]
                       (loop [i 0] (if (< i n) (let [p (bin/at x i) q (bin/at y i)] (if (= p q) (recur (inc i)) (- p q)))
                                       (- (bin/len x) (bin/len y))))))
(defn- ref-framed [e] [(bin/u32le (bin/len e)) e])
(defn- ref-encode [v]
  (cond (nil? v) ""
        (true? v) (ref-head 2)
        (false? v) (ref-head 1)
        (keyword? v) (let [ns (namespace v) nm (name v)]
                       (if (nil? ns) (ref-sized 7 nm)
                           (let [a (bin/len ns) z (bin/len nm)]
                             (if (and (<= a 255) (<= z 255)) (bin/join [(bin/of-ints [238 219 9 a]) ns (bin/u8 z) nm])
                                 (bin/join [(ref-head 10) (bin/u32le a) ns (bin/u32le z) nm])))))
        (string? v) (ref-sized 5 v)
        (integer? v) (if (and (>= v -2147483648) (<= v 2147483647))
                       (bin/join [(ref-head 3) (bin/u32le (if (neg? v) (+ v 4294967296) v))])
                       (let [lo (mod v 4294967296) hi (quot (- v lo) 4294967296)]
                         (bin/join [(ref-head 15) (bin/u32le lo) (bin/u32le (if (neg? hi) (+ hi 4294967296) hi))])))
        (map? v) (let [es (sort (fn [x y] (ref-cmp (first x) (first y))) (map (fn [[k x]] [(ref-encode k) (ref-encode x)]) v))]
                   (bin/join (into [(ref-head 237) (bin/u32le (count es))]
                                     (mapcat (fn [[k x]] (concat (ref-framed k) (ref-framed x))) es))))
        (set? v) (let [es (sort ref-cmp (map ref-encode v))]
                   (bin/join (into [(ref-head 238) (bin/u32le (count es))] (mapcat ref-framed es))))
        :else (let [es (mapv ref-encode v)]
                (bin/join (into [(ref-head 239) (bin/u32le (count es))] (mapcat ref-framed es))))))

(defn- root-sha
  "a value's root digest: its 64-byte slot's bytes 32..63 (FORMAT.md §2.1), the content image of the value"
  [x]
  (bin/hex (bin/slice (bin/from-b64 (vs.core/rt-slot-text x)) 32 64)))

(deftest the-one-copy-encoder-writes-the-joined-encoders-bytes
  (let [long-s (apply str (repeat 300 "q"))
        v {"status" "ok" "root_key" nil "pages" {"00ff" long-s "0011" "QUJD" "ab" ""}
           "rosters" {:principals {"alice" "aa"} :groups {"chat/moderators" #{"11" "22" long-s}} :quarantine #{}}
           "n" [1 -7 2147483648 -4294967296123 nil true false :admin :eve/coop (keyword (apply str (repeat 300 "k")))]
           "l" (list "x" [] {} #{}) "u8" (vs.core/rt-bin-str (bin/of-ints [0 1 2 254 255 238 219 7]))}]   ; a byte string: it decodes as one
    (doseq [[x _] golden] (is (= (bin/bin (ref-encode x)) (w/encode x)) (pr-str x)))
    (is (= (bin/bin (ref-encode v)) (w/encode v)) "a /deref-shaped value: every form, u8 and u32 lengths, nested")
    (let [d (w/decode (w/encode v))]
      (is (= v d))
      ;; a list travels as a vector (the wire's one sequence form): `=` holds across them, the digest is the vector's
      (is (= (root-sha (assoc v "l" (vec (get v "l")))) (root-sha d)) "the decoded value's root digest is the value's (M6)"))))

(deftest a-64-mb-pages-map-round-trips
  (let [base (loop [s (apply str (repeat 1024 "Q")) k 0] (if (= k 10) s (recur (vs.core/rt-bytes s s) (inc k))))
        pages (into {} (map (fn [i] (let [cid (str "page-" (+ 1000 i))] [cid (vs.core/rt-bytes cid base)]))) (range 64))
        want (+ 7 (reduce + (map (fn [[k x]] (+ 8 (+ 4 (.-length k)) (+ 7 (.-length x)))) pages)))
        m {"status" "ok" "pages" pages}
        p0 (vs.core/rt-memory-pages)
        e (w/encode m)
        p1 (vs.core/rt-memory-pages)]
    (println "EVE-WIRE-64MB body" (bin/len e) "B; wasm pages" p0 "->" p1)
    (is (= 1048576 (.-length base)))
    (is (= (+ 7 (+ 8 (+ 4 6) (+ 4 2)) (+ 8 (+ 4 5) want)) (bin/len e)) "the body is its pieces' total length")
    (let [d (w/decode e)]
      (is (= m d) "decoded back equal")
      (is (= (root-sha m) (root-sha d)) "its root digest unchanged (M6)"))))

(deftest a-message-cut-short-is-refused
  ;; a body off the network can end anywhere. Until U4 the reader took a missing length as NaN and handed it to the
  ;; kernel's cut: `EE DB 05` alone trapped the module (out of bounds memory access, MEASURED 2026-12-24 on 3409d0e2419)
  (doseq [v ["hi there" :admin :eve/coop 5 2147483648 [1 "a" nil] {"a" 1 "b" [1 "x"]} #{1 2}]]
    (let [b (bin/bin (w/encode v)) n (bin/len b)]
      (is (= v (w/decode b)) (pr-str v))
      (doseq [k (range 1 n)]
        (is (= :refused (try (w/decode (bin/slice b 0 k)) (catch :default _ :refused))) (str (pr-str v) " cut to " k))))))
