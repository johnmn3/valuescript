(ns vs-hot-path.type-word-test
  "L20 C1/C3 — a type's WORD is eve's, from its namespace-qualified name (eve's doc/unification/FORMAT-DECISIONS.md §7):
   Clojure's (hash \"ns/T\") = h, the type-id byte 0x40 + h mod 173 in bits 0-7 and the name hash h & 0xFFFFFF in bits
   8-31 — never the order a process defined its types in. A struct deftype carries its word in its block, a record in
   its mark, nil is the nil kind's 1; each protocol method's table holds, at the receiver's type-id byte, the word and the
   impl of the type that holds that byte. Two types of one byte (T5 and T6 below, both 0xb1) are told apart by the name
   hash: the second takes the lookup and answers its own impl.

   The literals are JVM-measured (Clojure 1.12.0, 2026-10-17 ET, the source read as UTF-8: -Dfile.encoding=UTF-8): (let [h
   (hash k)] (unchecked-int (bit-or (+ 0x40 (mod h 173)) (bit-shift-left (bit-and h 0xFFFFFF) 8)))) — the two non-ASCII
   names re-measured after a first reading whose source passed through a non-UTF-8 command line; eve's own literals
   reproduced: eve.deftype.type-id-test/Grape and
   /Apricot both type-id 0x50 (eve's test/eve/deftype/type_id_test.cljc). This file reads VS's rows (vs.core/rt-*), so it
   runs on VS only.

   MEASURED on the landed builder (main f1be9b6e8, 2026-10-17 ET): no such rows — the type had no word and a protocol call
   was two string-keyed hash lookups and a kind cond (macros.vs expand-defprotocol-leg, 15 µs, 4.5 KB of slab)."
  (:require [clojure.test :refer [deftest is]]))

(defprotocol Speak (speak [x]))
(deftype Dog [name] Speak (speak [_] [:dog name]))
(deftype Cat [lives])
(extend-type Cat Speak (speak [c] [:cat (.-lives c)]))
(defrecord Fish [n] Speak (speak [_] [:fish n]))
(deftype T5 [a] Speak (speak [_] [:t5 a]))
(deftype T6 [a] Speak (speak [_] [:t6 a]))
(deftype Unicode [x])

(deftest a-types-word-is-eves-from-its-name
  (is (= -2051287942 (vs.core/rt-type-word "vs-hot-path.type-word-test/Dog")))
  (is (= -2051287942 (vs.core/rt-tw-of (Dog. 1))))
  (is (= 1253369692 (vs.core/rt-tw-of (Cat. 1))))
  (is (= -1288893035 (vs.core/rt-tw-of (->Fish 1))))
  (is (= 1 (vs.core/rt-tw-of nil)))
  (is (= 64 (vs.core/rt-type-word "")))
  (is (= -1043607067 (vs.core/rt-type-word "a")))
  (is (= 1692971653 (vs.core/rt-type-word "vs-hot-path.type-word-test/Ünï")))
  (is (= 1915953492 (vs.core/rt-type-word "a/𝄞"))))

(deftest eves-own-literals
  (is (= 1955542352 (vs.core/rt-type-word "eve.deftype.type-id-test/Grape")))
  (is (= 0x50 (bit-and (vs.core/rt-type-word "eve.deftype.type-id-test/Grape") 0xFF)))
  (is (= 0x50 (bit-and (vs.core/rt-type-word "eve.deftype.type-id-test/Apricot") 0xFF))))

(deftest every-method-table-holds-its-types-impls
  (is (some? (vs.core/rt-ptab-get Speak--vs-t-speak (Dog. 1))))
  (is (some? (vs.core/rt-ptab-get Speak--vs-t-speak (Cat. 1))))
  (is (some? (vs.core/rt-ptab-get Speak--vs-t-speak (->Fish 1))))
  (is (nil? (vs.core/rt-ptab-get Speak--vs-t-speak 42))))

(deftest types-that-share-a-type-id-byte-answer-their-own-impls
  (is (= 0xb1 (bit-and (vs.core/rt-tw-of (T5. 1)) 0xFF)))
  (is (= 0xb1 (bit-and (vs.core/rt-tw-of (T6. 1)) 0xFF)))
  (is (not (= (vs.core/rt-tw-of (T5. 1)) (vs.core/rt-tw-of (T6. 1)))))
  (is (= [:t5 1] (speak (T5. 1))))
  (is (= [:t6 2] (speak (T6. 2))))
  (is (= [[:dog 1] [:cat 2] [:fish 3] [:t5 4] [:t6 5]]
         (mapv speak [(Dog. 1) (Cat. 2) (->Fish 3) (T5. 4) (T6. 5)]))))

(deftype Pt [^:int32 x ^:int32 y])
(defn pt-sum [p] (+ (.-x p) (.-y p)))
;; a rung frame (a loop of the tower's ops): the int32 field reads as a long, the sum boxed at the loop's exit
(defn pt-loop [p n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (.-x p))) s)))
(defprotocol Ld (ld [r off]))
(deftype Fx [^:int32 base] Ld (ld [_ off] (+ base off)))

(deftest a-field-reads-in-place
  (is (= 7 (.-lives (Cat. 7))))
  ;; an int32 field read in place is a program integer (an INT32 box): it prints, compares and adds as one
  (is (= [3 70000] [(.-x (Pt. 3 70000)) (.-y (Pt. 3 70000))]))
  (is (= "3 70000 -5" (str (.-x (Pt. 3 70000)) " " (.-y (Pt. 3 70000)) " " (.-x (Pt. -5 0)))))
  (is (= 70003 (pt-sum (Pt. 3 70000))))
  (is (= 12 (pt-loop (Pt. 3 0) 4)))
  (is (= 280000 (pt-loop (Pt. 70000 0) 4)))
  (is (= -15 (pt-loop (Pt. -5 0) 3)))
  (is (= "-15" (str (pt-loop (Pt. -5 0) 3))))
  (is (= 6 (pt-loop {:x 2} 3)))                          ;; not a Pt: the field by name (VS's `.-x` of a map), a Long
  (is (= 1003 (ld (Fx. 1000) 3)))
  (is (= 2147483648 (ld (Fx. 2147483647) 1)))           ;; past i32: the method's add is a long's
  (is (= "1003" (str (ld (Fx. 1000) 3))))
  (is (= "u" (.-x (Unicode. "u"))))
  (is (= [:cat nil] (speak (Cat. nil)))))
