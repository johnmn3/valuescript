(ns str-bytes-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as string]))
;; UP1 A2: a user namespace's `byte` is Clojure's checked cast; the one-byte string of vs/docs/abi.md §Bytes is
;; `vs.core/byte` (MEASURED on chain s6: (byte 233) threw "Value out of range for byte: 233")

;; FIXES-d2a.md D2b: `str` and the print rows render a 0x01-led string as a symbol only when a NAME follows the
;; 0x01 lead (the rule pr-str already had); the lone byte 0x01 is a one-byte string and renders as itself. MEASURED
;; before: `(str (byte 233) (byte 1) "x")` was the two bytes (233 120), `(apply str (map byte bs))` dropped every 0x01
;; of bs, `println` / `print-str` / `join` lost a lone 0x01 piece. Two or more bytes led by 0x01 are text since B1
;; (the-shared-carrier below; they were the symbol carrier until then).

(defn- bs [s] (vec (map (fn [i] (.charCodeAt s i)) (range (.-length s)))))   ;; the bytes of s

(deftest str-keeps-a-lone-0x01
  (is (= [233 1 120] (bs (str (vs.core/byte 233) (vs.core/byte 1) "x"))))
  (is (= [1] (bs (str (vs.core/byte 1)))))
  (is (= [97 1] (bs (str "a" (vs.core/byte 1)))))
  (is (= [1 97] (bs (str (vs.core/byte 1) "a"))))
  (is (= [1] (bs (str (char 1)))))
  (is (= [1 97 98] (bs (apply str [(vs.core/byte 1) "a" "b"]))))
  (is (= [0 1 2 255 1] (bs (apply str (map vs.core/byte [0 1 2 255 1])))))
  (is (= (vec (range 256)) (bs (apply str (map vs.core/byte (range 256)))))))

;; a direct call of 3..8 operands is one call (each operand rendered once, the pieces joined raw); it was a right fold
;; whose nested results were rendered again, so a lone 0x01 leading one read as a symbol (MEASURED on the first bake:
;; (str "a" (byte 1) (byte 0) "b") was [97 47 98], the NUL turned into a symbol's '/')
(deftest every-operand-count
  (is (= [97 1 0 98] (bs (str "a" (vs.core/byte 1) (vs.core/byte 0) "b"))))
  (is (= [97 1 120 121 122] (bs (str "a" (vs.core/byte 1) "x" "y" "z"))))
  (is (= [1 0 1 0 1 0] (bs (str (vs.core/byte 1) (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 0)))))
  (is (= [49 1 50 1 51 1 52] (bs (str 1 (vs.core/byte 1) 2 (vs.core/byte 1) 3 (vs.core/byte 1) 4))))
  (is (= [1 120 1 121 1 122 1 0] (bs (str (vs.core/byte 1) "x" (vs.core/byte 1) "y" (vs.core/byte 1) "z" (vs.core/byte 1) (vs.core/byte 0)))))
  (is (= "a:kfoob/c" (str "a" :k 'foo (symbol "b" "c"))))
  (is (= "x[1 2]nily" (str "x" [1 2] nil "nil" "y"))))

;; F22 (FIXES-sf3-f22.md): a `str` wider than the frame's call-direct slots — more than 6 operands in a uni frame
;; without u.d7/u.d8 or in a multi-arity fn, more than 8 in any frame — is folded by the emitter. The fold rendered
;; each nested result again, so a lone 0x01 leading one read as a symbol (MEASURED on bake A: 9 operands
;; (str "a" (byte 1) (byte 0) "d" … "i") gave [97 47 100 …], the NUL a symbol's '/'; 20 operands kept only the last
;; 0x01). The helpers below put the str in each frame that folds it: a multi-arity fn (u.d0..u.d6 only), a body
;; that also makes a 7-argument call (the uni frame then imports u.d7/u.d8: only 9+ operands fold), and a body with
;; a vector literal and a 9-argument call (a builder whose uni frame gaps that call frames it in wxc, whose wext
;; call arm folds past 8). `p` is nil in every call: the extra calls never run.
(defn- str7-multi ([] (str 1 (vs.core/byte 1) 2 (vs.core/byte 1) 3 (vs.core/byte 1) 4)) ([x] x))
(defn- str9-multi ([] (str "a" (vs.core/byte 1) (vs.core/byte 0) "d" "e" "f" "g" "h" "i")) ([x] x))
(defn- str9-uni-d78 [p]
  (when p (println 1 2 3 4 5 6 7))
  (str (vs.core/byte 1) "x" (vs.core/byte 1) "y" (vs.core/byte 1) "z" (vs.core/byte 1) (vs.core/byte 0) "w"))
(defn- str9-wxc [p]
  (when p (println [1] 2 3 4 5 6 7 8 9))
  (str (vs.core/byte 1) "x" (vs.core/byte 1) "y" (vs.core/byte 1) "z" (vs.core/byte 1) (vs.core/byte 0) "w"))
(def ^:private str20-top (str "a" (vs.core/byte 1) "c" (vs.core/byte 1) "e" (vs.core/byte 1) "g" (vs.core/byte 1) "i" (vs.core/byte 1)
                              "k" (vs.core/byte 1) "m" (vs.core/byte 1) "o" (vs.core/byte 1) "q" (vs.core/byte 1) "s" (vs.core/byte 1)))

(deftest wider-than-the-direct-slots
  (is (= [97 1 0 100 101 102 103 104 105] (bs (str "a" (vs.core/byte 1) (vs.core/byte 0) "d" "e" "f" "g" "h" "i"))))
  (is (= [49 1 50 1 51 1 52 1 53 1 54 1 55]
         (bs (str 1 (vs.core/byte 1) 2 (vs.core/byte 1) 3 (vs.core/byte 1) 4 (vs.core/byte 1) 5 (vs.core/byte 1) 6 (vs.core/byte 1) 7))))
  (is (= [97 1 99 1 101 1 103 1 105 1 107 1 109 1 111 1 113 1 115 1]
         (bs (str "a" (vs.core/byte 1) "c" (vs.core/byte 1) "e" (vs.core/byte 1) "g" (vs.core/byte 1) "i" (vs.core/byte 1)
                  "k" (vs.core/byte 1) "m" (vs.core/byte 1) "o" (vs.core/byte 1) "q" (vs.core/byte 1) "s" (vs.core/byte 1)))))
  (is (= [97 1 99 1 101 1 103 1 105 1 107 1 109 1 111 1 113 1 115 1] (bs str20-top)))
  (is (= [49 1 50 1 51 1 52] (bs (str7-multi))))
  (is (= [97 1 0 100 101 102 103 104 105] (bs (str9-multi))))
  (is (= [1 120 1 121 1 122 1 0 119] (bs (str9-uni-d78 nil))))
  (is (= [1 120 1 121 1 122 1 0 119] (bs (str9-wxc nil))))
  (testing "every operand is still rendered as str renders it: a symbol its name, a keyword its text, nil nothing"
    (is (= "a:kfoob/c[1 2]x1" (str "a" :k 'foo (symbol "b" "c") [1 2] nil "x" 1 nil)))
    ;; a U+0001-led piece is text, kept as its bytes (B1, b1_text_u0001_test.vs — Clojure 1.12.0's answer); this row
    ;; read it as a symbol's name, [33 102 111 111 …], until 2026-12-04
    (is (= [33 1 102 111 111 97 98 99 100 101 102 1] (bs (str "!" (bytes (vs.core/byte 1) "foo") "a" "b" "c" "d" "e" "f" (vs.core/byte 1)))))))

(deftest the-print-rows
  (is (= [1] (bs (print-str (vs.core/byte 1)))))
  (is (= [1 32 124 10] (bs (println-str (vs.core/byte 1) "|"))))
  (is (= [97 1 98] (bs (string/join "" [(vs.core/byte 97) (vs.core/byte 1) (vs.core/byte 98)]))))
  (is (= [97 1 98] (bs (string/join (vs.core/byte 1) ["a" "b"]))))
  (testing "pr-str printed the lone 0x01 as a string already (the rule the others now share)"
    (is (= "\"\\u0001\"" (pr-str (vs.core/byte 1))))
    (is (= "[\"\\u0001\"]" (pr-str [(vs.core/byte 1)])))))

;; a \u0001 escape reads as the byte (it always did: the reader's own string building concatenates raw) — a pin
(deftest u0001-escapes-read-as-the-byte
  (is (= [97 1 98] (bs "a\u0001b")))
  (is (= [1] (bs "\u0001")))
  (is (= [97 1 98] (bs (read-string "\"a\\u0001b\""))))
  (is (= [0 1 2] (bs (read-string (pr-str (bytes (vs.core/byte 0) (vs.core/byte 1) (vs.core/byte 2))))))))

(deftest symbols-print-as-their-names
  (is (= "foo" (str 'foo)))
  (is (= "a/b" (str (symbol "a" "b"))))
  (is (= "$p" (str "$" 'p)))
  (is (= "x foo a/b" (print-str 'x 'foo (symbol "a" "b"))))
  (is (= "[foo a/b]" (str ['foo (symbol "a" "b")])))
  (is (= "foo" (name 'foo)))
  (is (= "b" (name (symbol "a" "b"))))
  (is (= "a" (namespace (symbol "a" "b"))))
  (is (= "/" (str (symbol "/")))))

(deftest keyword-text
  (is (= ":k" (str :k)))
  (is (= ":a/b" (str :a/b)))
  (is (= "k" (name :k)))
  (is (= "b" (name :a/b)))
  (is (= "a" (namespace :a/b)))
  (is (= ":k :a/b" (print-str :k :a/b))))

(deftest the-shared-carrier
  ;; two or more bytes led by 0x01 are TEXT, as Clojure 1.12.0 reads U+0001 then "foo" (B1, b1_text_u0001_test.vs: str,
  ;; join, apply str and print pass it unchanged). Until 2026-12-04 this case pinned the older carrier rule — such a
  ;; string was the symbol `foo`, = to 'foo, and str rendered it as "foo" — which B1's rows replaced.
  (testing "two or more bytes led by 0x01: text — no symbol, and str and bytes keep the bytes"
    (let [s (bytes (vs.core/byte 1) "foo")]
      (is (not (symbol? s)))
      (is (not= 'foo s))
      (is (= s (str s)))
      (is (= [1 102 111 111] (bs (bytes s))))
      (is (= [33 1 102 111 111] (bs (bytes "!" s))))
      (is (= [33 1 102 111 111] (bs (str "!" s))))))
  (testing "the lone 0x01 still passes the carrier test; only the printers read it as a byte"
    (is (symbol? (vs.core/byte 1)))
    (is (= "" (name (vs.core/byte 1))))
    (is (= [1] (bs (symbol ""))))))
