(ns lineedit-test
  "The line editor's IO-free core, key by key: vs.term.lineedit/feed over byte strings, no terminal. Run with
   VS_TEST_DIR=vs/term/test vs/bin/vs test -v (vs/term/README.md). The PTY suite (vs/term/test/pty_test.py) drives
   the same editor through a real terminal and the wasmtime host."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.term.lineedit :as le]))

(def E (vs.core/byte 27))
(defn k [& parts] (apply bytes parts))
(def words ["map" "mapv" "mapcat" "max" "reduce" "reductions" "println"])
(def opts {:prompt "vs> " :cols 80
           :complete (fn [p] (filter (fn [w] (str/starts-with? w p)) words))})
(defn ed0 [] (le/begin-line (le/make-editor opts)))
(defn run [s] (le/feed (ed0) s))
(defn txt [s] (le/text (run s)))
(defn done [s] (:done (run s)))

(deftest inserting-and-deleting
  (is (= "abc" (txt "abc")))
  (is (= "ab" (txt (k "abc" (vs.core/byte 127)))))
  (is (= "ab" (txt (k "abc" (vs.core/byte 8)))))
  (is (= "ac" (txt (k "abc" E "[D" E "[D" E "[3~"))))
  (is (= "bc" (txt (k "abc" (vs.core/byte 1) (vs.core/byte 4)))) "C-d deletes under the cursor on a non-empty line")
  (is (= "aXbc" (txt (k "abc" E "[D" E "[DX"))))
  (is (= "abcX" (txt (k "abc" E "[D" E "[C" "X")))))

(deftest home-end-and-control-a-at-a-chunk-start
  (is (= "Zabc!" (txt (k "abc" (vs.core/byte 1) "Z" (vs.core/byte 5) "!"))))
  (is (= "Zabc!" (txt (k "abc" E "[H" "Z" E "[F" "!"))))
  (is (= "Zabc!" (txt (k "abc" E "[1~" "Z" E "[4~" "!"))))
  (is (= "Zabc!" (txt (k "abc" E "OH" "Z" E "OF" "!"))))
  (testing "a chunk led by 0x01 (C-a) is a key, not the symbol carrier"
    (let [ed (le/feed (le/feed (ed0) "abc") (k (vs.core/byte 1)))]
      (is (= 0 (:pos ed)))
      (is (= "Zabc" (le/text (le/feed ed "Z")))))))

(deftest word-motion
  (is (= "foo X bar" (txt (k "foo bar" E "b" "X "))))
  (is (= 4 (:pos (run (k "foo bar" E "b")))))
  (is (= 3 (:pos (run (k "foo bar" (vs.core/byte 1) E "f")))))
  (is (= 4 (:pos (run (k "foo bar" E "[1;5D")))))
  (is (= 3 (:pos (run (k "foo bar" (vs.core/byte 1) E "[1;5C")))))
  (is (= "foo " (txt (k "foo bar" (vs.core/byte 23)))) "C-w kills the whitespace-delimited word")
  (is (= "(foo " (txt (k "(foo bar-baz" (vs.core/byte 23)))))
  (is (= "(foo bar-" (txt (k "(foo bar-baz" E (vs.core/byte 127)))) "M-Backspace kills the alphanumeric word")
  (is (= " bar" (txt (k "foo bar" (vs.core/byte 1) E "d")))))

(deftest kill-and-yank
  (is (= "ab" (txt (k "abcd" E "[D" E "[D" (vs.core/byte 11)))))
  (is (= "cd" (txt (k "abcd" E "[D" E "[D" (vs.core/byte 21)))))
  (is (= "abcdcd" (txt (k "abcd" E "[D" E "[D" (vs.core/byte 11) (vs.core/byte 25) (vs.core/byte 25)))))
  (is (= "acb" (txt (k "abc" E "[D" (vs.core/byte 20)))) "C-t transposes")
  (is (= "bac" (txt (k "abc" (vs.core/byte 1) E "[C" (vs.core/byte 20)))))
  (is (= "acb" (txt (k "abc" (vs.core/byte 20)))) "C-t at the end swaps the last two"))

(deftest accept-and-typeahead
  (is (= [:line "hello"] (done (k "hello\r"))))
  (is (= [:line "hello"] (done (k "hello\n"))))
  (let [ed (run (k "one\rtwo"))]
    (is (= [:line "one"] (:done ed)))
    (is (= "two" (:pending ed)) "bytes after Enter wait for the next line")
    (is (= "two" (le/text (le/begin-line ed))))))

(deftest interrupt-and-eof
  (let [ed (run (k "half a line" (vs.core/byte 3)))]
    (is (= [:interrupt] (:done ed)))
    (is (str/includes? (le/out-str ed) "^C"))
    (is (str/ends-with? (le/out-str ed) (k "^C\r\n" E "[?2004l")) "^C is written at the input's end, before the new line")
    (testing "the session survives: the next line edits normally"
      (is (= [:line "next"] (:done (le/feed (le/begin-line ed) "next\r"))))))
  (is (= [:eof] (done (k (vs.core/byte 4)))))
  (is (nil? (done (k "x" (vs.core/byte 4)))) "C-d on a non-empty line at its end is a no-op"))

(deftest history
  (let [ed (le/make-editor opts)
        ed (le/feed (le/begin-line ed) "first\r")
        ed (le/feed (le/begin-line ed) "second\r")
        ed (le/feed (le/begin-line ed) "second\r")
        ed (le/feed (le/begin-line ed) "   \r")]
    (is (= ["first" "second"] (:history ed)) "a repeat of the last entry and a blank line are not added")
    (is (= "second" (le/text (le/feed (le/begin-line ed) (k E "[A")))))
    (is (= "first" (le/text (le/feed (le/begin-line ed) (k E "[A" E "[A")))))
    (is (= "first" (le/text (le/feed (le/begin-line ed) (k E "[A" E "[A" E "[A")))) "the oldest entry stays")
    (is (= "second" (le/text (le/feed (le/begin-line ed) (k E "[A" E "[A" E "[B")))))
    (is (= "draft" (le/text (le/feed (le/begin-line ed) (k "draft" E "[A" E "[B")))) "down past the newest restores the draft")
    (is (= "first" (le/text (le/feed (le/begin-line ed) (k (vs.core/byte 16) (vs.core/byte 16))))) "C-p")
    (is (= [:line "first"] (:done (le/feed (le/begin-line ed) (k E "[A" E "[A" "\r")))))
    (is (= 2 (count (:history (le/make-editor {:history ["a" "b"]})))) "the history seam seeds it")))

(deftest multi-line
  (is (nil? (done (k "(defn f [x]\r"))) "Enter on an open form inserts a newline")
  (is (= "(defn f [x]\n" (txt (k "(defn f [x]\r"))))
  (is (= [:line "(defn f [x]\n  x)"] (done (k "(defn f [x]\r  x)\r"))))
  (is (= "a\nb" (txt (k "a" E "\rb"))) "M-Enter inserts a newline in a complete form")
  (testing "Up and Down move between the lines of the input before they reach the history"
    (let [ed (run (k "(a\rbcd" E "[A"))]
      (is (= 2 (:pos ed)))
      (is (= 5 (:pos (le/feed ed (k E "[B")))))))
  (testing "Home and End are per line"
    (is (= 3 (:pos (run (k "(a\rbcd" (vs.core/byte 1))))))
    (is (= "(aZ\nbcd" (txt (k "(a\rbcd" E "[A" (vs.core/byte 5) "Z"))))))

(deftest completion
  (is (= "(println" (txt (k "(pri" (vs.core/byte 9)))) "one candidate replaces the prefix")
  (is (= "(ma" (txt (k "(ma" (vs.core/byte 9)))) "no common extension: the text stays")
  (is (= "(reduc" (txt (k "(r" (vs.core/byte 9)))) "several: their common prefix")
  (is (str/includes? (le/out-str (run (k "(zz" (vs.core/byte 9)))) (vs.core/byte 7)) "no candidate rings the bell")
  (let [out (le/out-str (run (k "(ma" (vs.core/byte 9) (vs.core/byte 9))))]
    (is (str/includes? out "mapcat") "a second Tab lists them")
    (is (< (str/index-of out "vs> (ma") (str/index-of out "mapcat")) "the typed input is drawn above the list")
    (is (str/includes? out "max")))
  (testing "the seam is replaceable without the editor knowing"
    (let [ed (le/begin-line (le/make-editor {:complete (fn [p] (if (= p "x") ["xyzzy"] []))}))]
      (is (= "xyzzy" (le/text (le/feed ed (k "x" (vs.core/byte 9)))))))))

(deftest bracketed-paste
  (is (= "a\nb\nc" (txt (k E "[200~a\r\nb\rc" E "[201~"))) "CR LF and CR become newlines, nothing is accepted")
  (is (nil? (done (k E "[200~(x)\r" E "[201~"))))
  (is (= "ab" (txt (k E "[200~a" (vs.core/byte 3) "b" E "[201~"))) "control bytes in a paste are dropped, C-c is not an interrupt")
  (testing "a paste split across chunks"
    (let [ed (le/feed (le/feed (le/feed (ed0) (k E "[200~hel")) (k "lo" E "[20")) (k "1~!"))]
      (is (= "hello!" (le/text ed))))))

(deftest in-band-events-and-split-sequences
  (let [ed (run (k "ab" E "[8;30;100t" "c"))]
    (is (= "abc" (le/text ed)) "a size report is an event, not text")
    (is (= 100 (:cols ed)))
    (is (= 30 (:rows ed))))
  (let [ed (le/feed (run (k "ab" E)) (k "[DX"))]
    (is (= "aXb" (le/text ed)) "an escape sequence split across chunks"))
  (let [ed (le/feed (run (k "a" (vs.core/byte 0xC3))) (k (vs.core/byte 0xA9) "b"))]
    (is (= 3 (count (:buf ed))) "a UTF-8 sequence split across chunks is one code point")
    (is (= (k "a" (vs.core/byte 0xC3) (vs.core/byte 0xA9) "b") (le/text ed)))))

(deftest widths-and-wrapping
  (is (= 2 (le/cp-width (k (vs.core/byte 0xE4) (vs.core/byte 0xB8) (vs.core/byte 0xAD)))) "a CJK ideograph is two columns")
  (is (= 1 (le/cp-width (k (vs.core/byte 0xC3) (vs.core/byte 0xA9)))))
  (is (= 0 (le/cp-width (k (vs.core/byte 0xCC) (vs.core/byte 0x81)))) "a combining mark takes none")
  (is (= 4 (le/display-width (k E "[32mvs> " E "[0m"))) "colors take no columns")
  (let [ed (le/feed (le/begin-line (le/make-editor {:prompt "> " :cols 10})) "12345678")]
    (is (= {:cursor [1 0] :end [0 10]} (select-keys (le/layout ed) [:cursor :end]))
        "an exactly full row puts the cursor at the next row's start")
    (is (str/includes? (le/out-str ed) "12345678\r\n") "the redraw moves past the pending wrap"))
  (let [ed (le/feed (le/begin-line (le/make-editor {:prompt "> " :cols 10})) "123456789abc")]
    (is (= [1 4] (:cursor (le/layout ed))))
    (is (= 2 (:rend-rows ed)))))

(deftest balanced
  (is (le/balanced? "(+ 1 2)"))
  (is (not (le/balanced? "(+ 1")))
  (is (le/balanced? "\"(\""))
  (is (not (le/balanced? "\"abc")))
  (is (le/balanced? "\\("))
  (is (le/balanced? "(a ; )\n)"))
  (is (le/balanced? "")))

(deftest the-driver
  (let [chunks (atom ["hel" "lo\r(a" "\rb)\r" (k (vs.core/byte 4))])
        out (atom [])
        io {:read (fn [] (let [c (first @chunks)] (swap! chunks rest) c))
            :write (fn [s] (swap! out conj s))}
        [ed k1 r1] (le/read-line! (le/make-editor opts) io)
        [ed k2 r2] (le/read-line! ed io)
        [ed k3 r3] (le/read-line! ed io)]
    (is (= [:line "hello"] [k1 r1]))
    (is (= [:line "(a\nb)"] [k2 r2]))
    (is (= :eof k3))
    (is (nil? r3))
    (is (str/includes? (apply str @out) "vs> "))))

(deftest a-typed-keyword-is-still-a-line
  (let [chunks (atom [":eof\r" ":interrupt\r" (k (vs.core/byte 4))])
        io {:read (fn [] (let [c (first @chunks)] (swap! chunks rest) c)) :write (fn [s] nil)}
        [ed k1 r1] (le/read-line! (le/make-editor opts) io)
        [ed k2 r2] (le/read-line! ed io)
        [ed k3 r3] (le/read-line! ed io)]
    (is (= :line k1) "a line `:eof` is a line, not the end of input")
    (is (= ":eof" r1))
    (is (= :line k2))
    (is (= :eof k3))))
