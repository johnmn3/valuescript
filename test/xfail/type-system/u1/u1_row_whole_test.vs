;; gaps: TS-U1.10
(ns u1-row-whole-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.6, §3's ledger of 2026-12-18): a type
   line is written whole or not at all. Written 2026-12-18, not built, not run.
   - Three eve.atom records of 97c8a4f76d7 carry a type line cut at 65,517 bytes of name and text: the embedder's row
     buffer held 65,535 bytes of a row and dropped the rest (src/engine/aot/vs-embed-native.c line_byte; the buffer
     grows now). vs.toolchain.records/type-text-whole? is the second guard: units-of refuses an F row whose text does
     not close (`records: type-line-cut: …`), so a row cut anywhere on its way writes no line.
   - vs.toolchain.session/type-fits? measures the text in bytes, as its limit is stated: it read `count`, a string's
     chars."
  (:require [clojure.test :refer [deftest is]]
            [vs.toolchain.records :as rec]
            [vs.toolchain.session :as ses]))

(deftest a-whole-text-closes
  (is (rec/type-text-whole? ":long"))
  (is (rec/type-text-whole? "[:fn [[] :long]]"))
  (is (rec/type-text-whole? "[:all [t0] [[:Get t0 :k t1]] [:fn [[t0] [:named {:a :long}]]]]"))
  (is (rec/type-text-whole? "[:any [:refused \"a ] in a \\\"string\\\" [\"]]"))    ;; brackets and quotes inside a string
  (is (rec/type-text-whole? "[:any [:no-summary \"a\\\\\"]]")))                     ;; a string ending in a backslash

;; NEGATIVE: each way a cut row reads
(deftest a-cut-text-does-not-close
  (is (not (rec/type-text-whole? "[:fn [[] [:any :apply-un")))                      ;; the three eve.atom lines' ending
  (is (not (rec/type-text-whole? "[:fn [[] :long]")))                               ;; one bracket short
  (is (not (rec/type-text-whole? "[:any [:no-summary \"vs.core/rt-")))              ;; inside a string
  (is (not (rec/type-text-whole? "[:fn [[] :long]]]")))                             ;; a close with nothing open
  (is (not (rec/type-text-whole? "[:fn [[] :long]]#<cut>")))                        ;; THE SESSION's mark of a byte not read
  (is (not (rec/type-text-whole? "{:a [:b }"))))

(defn- wide [n] (apply str (repeat n (str (char 233)))))   ;; n chars of two bytes each

(deftest the-limit-is-in-bytes
  (is (ses/type-fits? (wide 5108) 10216) "5,108 chars, 10,216 bytes: the limit itself")
  (is (not (ses/type-fits? (wide 5109) 10216)) "5,109 chars, 10,218 bytes: over in bytes, under in chars")
  (is (ses/type-fits? (wide 5109) nil) "no limit: every text"))
