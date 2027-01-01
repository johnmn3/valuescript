(ns utf8-valid-end-test
  (:require [clojure.test :refer [deftest is testing]]
            [java.nio.charset.Charset :as cs]))
;; vs.core/rt-utf8-valid-end [bs k]: the first byte >= k where bs stops being UTF-8 a JDK decoder accepts, or its byte
;; length. ValueScript only: it calls the runtime's row, and the decoder that streams over it.

(defn- bs [xs] (apply bytes (map vs.core/byte xs)))
(defn- end ([xs] (end xs 0)) ([xs k] (vs.core/rt-utf8-valid-end (bs xs) k)))

(deftest valid-to-the-end
  (doseq [xs [[97] [1 97] [0xC2 0x80] [0xDF 0xBF] [0xE0 0xA0 0x80] [0xED 0x9F 0xBF] [0xEE 0x80 0x80] [0xEF 0xBF 0xBF]
              [0xF0 0x90 0x80 0x80] [0xF4 0x8F 0xBF 0xBF]]
          pad (range 10)]
    (is (= (+ pad (count xs)) (end (concat (repeat pad 97) xs))) (str pad " then " xs))))

(deftest stops-at-the-first-bad-byte
  (doseq [xs [[0x80] [0xBF] [0xC0 0x80] [0xC1 0xBF] [0xC2 65] [0xE0 0x9F 0xBF] [0xE2 0x28 0xA1] [0xE2 0x82 0x28]
              [0xED 0xA0 0x80] [0xED 0xBF 0xBF] [0xF0 0x8F 0xBF 0xBF] [0xF0 0x9F 0x98 65] [0xF4 0x90 0x80 0x80] [0xF5] [0xFF]
              ;; cut off by the end
              [0xC2] [0xE2] [0xE2 0x82] [0xED 0xA0] [0xF0] [0xF0 0x9F] [0xF0 0x9F 0x98]]
          pad (range 10)]
    (is (= pad (end (concat (repeat pad 97) xs))) (str pad " then " xs))))

(deftest from-k
  (is (= 0 (vs.core/rt-utf8-valid-end "" 0)))
  (is (= 3 (end [97 98 99] 3)))
  (is (= 3 (end [97 98 99] 9)))
  (is (= 5 (end [0xFF 97 0xE2 0x82 0xAC] 1)))
  (is (= 1 (end [0xC3 0xA9] 1)))   ;; k inside a character: that byte begins none
  (is (= 4 (end [0xFF 97 98 99 0xFF 97] 1))))

(deftest a-string-of-pieces
  ;; a text joined from long pieces may be a rope: the row reads its copy, and the text is unchanged after it
  (let [p (apply str (repeat 9000 "é")) s (str p p p)]
    (is (= 54000 (vs.core/rt-utf8-valid-end s 0)))
    (is (= 54000 (vs.core/rt-utf8-valid-end s 18000)))
    (is (= (str p p p) s))))

(deftest streaming
  (testing "a cut-off character waits for the next bytes unless this is the end"
    (is (= ["a" 1] (cs/-utf8-decode-part (bs [97 0xC3]) 0 false)))
    (is (= ["a�" 2] (cs/-utf8-decode-part (bs [97 0xC3]) 0 true)))
    (is (= ["" 0] (cs/-utf8-decode-part (bs [0xF0 0x9F 0x98]) 0 false)))
    (is (= ["�b" 2] (cs/-utf8-decode-part (bs [0xFF 98 0xE2 0x82]) 0 false))))
  (testing "from a byte past the start"
    (is (= ["é" 3] (cs/-utf8-decode-part (bs [97 0xC3 0xA9]) 1 true)))
    (is (= ["" 1] (cs/-utf8-decode-part (bs [97]) 1 true)))))
