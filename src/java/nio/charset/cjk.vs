(ns java.nio.charset.cjk
  "The Japanese codecs of java.nio.charset.Charset (UP1 A6b): Shift_JIS, EUC-JP and ISO-2022-JP over ASCII, JIS X
   0201 katakana (Shift_JIS, EUC-JP) and the JIS X 0208 kana rows 4 and 5 with five row-1 marks; any other JIS X
   0208 character (a kanji) is unmappable — `?` on encode, U+FFFD on decode — a documented gap of the shim. Bytes are
   VS byte strings, text VS strings. Charset/-encode and -decode-part dispatch here; the signatures are theirs:
   (sjis-encode text) -> bytes, (sjis-decode bs eof?) -> [text consumed], likewise eucjp- and iso2022jp-." {:vs/lang true})

(defn- code-points [s] (mapv int (seq s)))
(defn- from-code-points [cps]
  (apply str (map (fn [c] (if (and (>= c 55296) (<= c 57343)) "\uFFFD" (char c))) cps)))

;; ── the Japanese charsets over the kana rows ─────────────────────────────────────────────────────────────
;; JIS X 0208 [row-byte col-byte] <-> code point for the rows served: row 1's five marks, row 4 (hiragana
;; U+3041-3093), row 5 (katakana U+30A1-30F6)
(defn- jis->cp [j1 j2]
  (cond (and (= j1 36) (>= j2 33) (<= j2 115)) (+ 12353 (- j2 33))
        (and (= j1 37) (>= j2 33) (<= j2 118)) (+ 12449 (- j2 33))
        (= j1 33) (get {33 12288 34 12289 35 12290 38 12539 60 12540} j2)
        :else nil))

(defn- cp->jis [c]
  (cond (and (>= c 12353) (<= c 12435)) [36 (+ 33 (- c 12353))]
        (and (>= c 12449) (<= c 12534)) [37 (+ 33 (- c 12449))]
        :else (get {12288 [33 33] 12289 [33 34] 12290 [33 35] 12539 [33 38] 12540 [33 60]} c)))

(defn sjis-encode [s]
  (apply bytes
         (map (fn [c]
                (cond (< c 128) (vs.core/byte c)
                      (and (>= c 65377) (<= c 65439)) (vs.core/byte (+ 161 (- c 65377)))
                      :else (let [j (cp->jis c)]
                              (if (nil? j)
                                (vs.core/byte 63)
                                (let [j1 (first j) j2 (second j)]
                                  (bytes (vs.core/byte (+ (bit-shift-right (inc j1) 1) (if (<= j1 94) 112 176)))
                                         (vs.core/byte (+ j2 (if (odd? j1) (if (>= j2 96) 32 31) 126)))))))))
              (code-points s))))

(defn sjis-decode [bs eof?]
  (let [n (vs.core/byte-count bs)]
    (loop [k 0 out []]
      (if (>= k n)
        [(from-code-points out) n]
        (let [b (.charCodeAt bs k)]
          (cond
            (< b 128) (recur (inc k) (conj out b))
            (and (>= b 161) (<= b 223)) (recur (inc k) (conj out (+ 65377 (- b 161))))
            (or (and (>= b 129) (<= b 159)) (and (>= b 224) (<= b 252)))
              (if (>= (inc k) n)
                (if eof? (recur n (conj out 65533)) [(from-code-points out) k])
                (let [t (.charCodeAt bs (inc k))]
                  (if (or (< t 64) (= t 127) (> t 252))
                    (recur (inc k) (conj out 65533))
                    (let [base (if (<= b 159) 112 176)
                          j1 (if (>= t 159) (* 2 (- b base)) (dec (* 2 (- b base))))
                          j2 (if (>= t 159) (- t 126) (- t (if (>= t 128) 32 31)))
                          c (jis->cp j1 j2)]
                      (recur (+ k 2) (conj out (if (nil? c) 65533 c)))))))
            :else (recur (inc k) (conj out 65533))))))))

(defn eucjp-encode [s]
  (apply bytes
         (map (fn [c]
                (cond (< c 128) (vs.core/byte c)
                      (and (>= c 65377) (<= c 65439)) (bytes (vs.core/byte 142) (vs.core/byte (+ 161 (- c 65377))))
                      :else (let [j (cp->jis c)]
                              (if (nil? j)
                                (vs.core/byte 63)
                                (bytes (vs.core/byte (+ 128 (first j))) (vs.core/byte (+ 128 (second j))))))))
              (code-points s))))

(defn eucjp-decode [bs eof?]
  (let [n (vs.core/byte-count bs)]
    (loop [k 0 out []]
      (if (>= k n)
        [(from-code-points out) n]
        (let [b (.charCodeAt bs k)]
          (cond
            (< b 128) (recur (inc k) (conj out b))
            (or (= b 142) (and (>= b 161) (<= b 254)))
              (if (>= (inc k) n)
                (if eof? (recur n (conj out 65533)) [(from-code-points out) k])
                (let [t (.charCodeAt bs (inc k))]
                  (cond (or (< t 161) (> t 254)) (recur (inc k) (conj out 65533))
                        (= b 142) (recur (+ k 2) (conj out (if (<= t 223) (+ 65377 (- t 161)) 65533)))
                        :else (let [c (jis->cp (- b 128) (- t 128))]
                                (recur (+ k 2) (conj out (if (nil? c) 65533 c)))))))
            (= b 143) (if (> (+ k 3) n)
                        (if eof? (recur n (conj out 65533)) [(from-code-points out) k])
                        (recur (+ k 3) (conj out 65533)))
            :else (recur (inc k) (conj out 65533))))))))

(def -esc-ascii "ESC ( B, the switch to ASCII" (bytes (vs.core/byte 27) (vs.core/byte 40) (vs.core/byte 66)))
(def -esc-jis "ESC $ B, the switch to JIS X 0208" (bytes (vs.core/byte 27) (vs.core/byte 36) (vs.core/byte 66)))

(defn iso2022jp-encode [s]
  (loop [cs (code-points s) jis? false out []]
    (if (empty? cs)
      (apply bytes (if jis? (conj out -esc-ascii) out))
      (let [c (first cs) j (if (< c 128) nil (cp->jis c))]
        (cond
          (< c 128) (recur (rest cs) false (conj (if jis? (conj out -esc-ascii) out) (vs.core/byte c)))
          (nil? j) (recur (rest cs) false (conj (if jis? (conj out -esc-ascii) out) (vs.core/byte 63)))
          :else (recur (rest cs) true
                       (conj (if jis? out (conj out -esc-jis))
                             (bytes (vs.core/byte (first j)) (vs.core/byte (second j))))))))))

(defn iso2022jp-decode [bs eof?]
  (let [n (vs.core/byte-count bs)]
    (loop [k 0 jis? false out []]
      (if (>= k n)
        [(from-code-points out) n]
        (let [b (.charCodeAt bs k)]
          (cond
            (= b 27) (if (> (+ k 3) n)
                       (if eof? (recur n jis? (conj out 65533)) [(from-code-points out) k])
                       (let [b1 (.charCodeAt bs (inc k)) b2 (.charCodeAt bs (+ k 2))]
                         (cond (and (= b1 36) (or (= b2 66) (= b2 64))) (recur (+ k 3) true out)
                               (and (= b1 40) (or (= b2 66) (= b2 74))) (recur (+ k 3) false out)
                               :else (recur (inc k) jis? (conj out 65533)))))
            (and jis? (>= b 33) (<= b 126))
              (if (>= (inc k) n)
                (if eof? (recur n jis? (conj out 65533)) [(from-code-points out) k])
                (let [c (jis->cp b (.charCodeAt bs (inc k)))] (recur (+ k 2) jis? (conj out (if (nil? c) 65533 c)))))
            (< b 128) (recur (inc k) jis? (conj out b))
            :else (recur (inc k) jis? (conj out 65533))))))))

