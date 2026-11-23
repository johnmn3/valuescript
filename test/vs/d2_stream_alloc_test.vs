;; vs-test-timeout: 1500
(ns d2-stream-alloc-test
  "Lane D2 (2026-11-23): the stream directions — io to io, io to disk, disk to io, disk to disk, io to an atom, atom to
   atom, atom to disk — answer what they answered, and allocate per element no more than their bars. A bar is the
   per-line allocation of the direction's loop, read as the difference of two runs (1,000 and 2,000 lines of 16 B), so
   a fixed cost (a reader made, a file opened) cancels and only what grows with the lines is barred. Every bar names
   its measurement before the change (pair 9556c54e, `vs run --workers 1`) and after it.
   The file-backed directions need a writable /tmp in the working directory, as pkt_a6b_java_io_test's file-backed
   half does: cd \"$(mktemp -d)\" && mkdir tmp && <worktree>/bin/vs test d2_stream_alloc"
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.java.io :as io]
            [clojure.string :as str]
            [vs.interop :as i]
            [vs.memstat :as m]))

;; THE BARS, bytes a line, each this file's own measurement with a quarter's headroom. Before the lane (pair 9556c54e,
;; `vs run --workers 1`, the same loops at top level): disk -> disk 195,106 · disk -> io 158,533 · atom -> disk 41,018 ·
;; io -> io 4,385 · atom -> atom 987 (io -> disk and io -> atom were first read after the reader change: 19,921 · 1,144).
;; MEASURED here (2026-11-23, this file run on pair 9556c54e, the reader's and writer's state the stream itself):
;; disk -> disk 13,248 · disk -> io 9,671 · io -> io 4,459 · io -> disk 6,755 · io -> atom 797 · atom -> atom 1,949
;; (closed-over atoms) · atom -> disk 6,977. What remains is named in each: vs.interop/invoke's dispatch per .write /
;; .newLine / readLine and the map `get` it and the shims make (608 B a keyword lookup, measured), println's join and
;; concat (prog--println--1 — the println-cap row is in vs.core's records and reaches programs at the landing), the lazy
;; line-seq cell per line (cons + lazy-seq, 928 B measured), and swap!'s commit protocol per element (672 B measured).
(def DISK-DISK 16500)
(def DISK-IO 12000)
(def IO-IO 5600)
(def IO-DISK 8500)
(def IO-ATOM 1000)
(def ATOM-ATOM 2500)
(def ATOM-DISK 8700)

(defn- alloc-of
  "[value bytes-allocated] of (thunk)"
  [thunk]
  (m/lap!)
  (let [r (thunk)
        [a _] (m/lap-bytes (m/lap!))]
    [r a]))

(defn- per-line
  "bytes allocated per line by (f n): the run of 2,000 lines less the run of 1,000, over 1,000 (one warm run first)"
  [f]
  (f 1000)
  (let [[_ a1] (alloc-of (fn [] (f 1000)))
        [_ a2] (alloc-of (fn [] (f 2000)))]
    (quot (- a2 a1) 1000)))

(defn- lines-text [n] (apply str (map (fn [k] (str "line-number-" k "\n")) (range n))))

(defn- tmp-file [] (try (java.io.File/createTempFile "d2io" ".txt") (catch :default e nil)))

(defn- path [f] (i/invoke f "getPath"))

(defn- thrown [f] (try (f) :no-throw (catch :default e [(i/class-name-of e) (ex-message e)])))

;; ── value equality: the reader's text mode and the writer's file mode answer what the buffered stack answered ─────
(deftest reader-text-mode-answers
  (let [f (tmp-file)]
    (if (nil? f)
      (println "SKIP reader-text-mode-answers: no writable /tmp in the working directory")
      (do
        (testing "readLine: every line, the last without its newline, an empty line, then nil"
          (spit (path f) "one\ntwo\n\nfour\nfive")
          (let [r (io/reader f)]
            (is (= ["one" "two" "" "four" "five" nil] (vec (repeatedly 6 (fn [] (i/invoke r "readLine"))))))
            (i/invoke r "close")))
        (testing "line-seq is the lines, and a trailing newline adds no empty line"
          (spit (path f) "a\nb\n")
          (is (= ["a" "b"] (with-open [r (io/reader f)] (vec (line-seq r)))))
          (spit (path f) "")
          (is (= [] (with-open [r (io/reader (path f))] (vec (line-seq r))))))
        (testing "non-ASCII text reads as its characters"
          (spit (path f) "aé\n漢😀\n")
          (is (= ["aé" "漢😀"] (with-open [r (io/reader f)] (vec (line-seq r))))))
        (testing "a CR or CRLF text ends lines as BufferedReader does (the buffered path)"
          (spit (path f) "a\r\nb\rc\nd")
          (is (= ["a" "b" "c" "d"] (with-open [r (io/reader f)] (vec (line-seq r))))))
        (testing "read, mark and reset after readLine continue at the same character"
          (spit (path f) "ab\ncd\nef")
          (let [r (io/reader f)
                l1 (i/invoke r "readLine")
                c (i/invoke r "read")
                _ (i/invoke r "mark" 10)
                d (i/invoke r "read")
                _ (i/invoke r "reset")
                l2 (i/invoke r "readLine")
                l3 (i/invoke r "readLine")]
            (is (= ["ab" 99 100 "d" "ef"] [l1 c d l2 l3]))
            (i/invoke r "close")
            (is (= ["java.io.IOException" "Stream closed"] (thrown (fn [] (i/invoke r "readLine")))))))
        (testing "malformed UTF-8 is replaced as the JDK's decoder replaces it"
          (let [o (io/output-stream f)] (i/invoke o "write" [97 -1 10 98]) (i/invoke o "close"))
          (is (= [[97 65533] [98]] (with-open [r (io/reader f)] (mapv (fn [l] (mapv int l)) (line-seq r))))))
        (testing "a missing file is FileNotFoundException naming it"
          (let [p (str (path f) ".nope")]
            (is (= ["java.io.FileNotFoundException" (str p " (No such file or directory)")]
                   (thrown (fn [] (io/reader p)))))))))))

(deftest writer-file-mode-answers
  (let [f (tmp-file)]
    (if (nil? f)
      (println "SKIP writer-file-mode-answers: no writable /tmp in the working directory")
      (do
        (testing "write, newLine, append and flush reach the file; close writes the rest"
          (let [w (io/writer f)]
            (i/invoke w "write" "one")
            (i/invoke w "newLine")
            (i/invoke w "write" "tw")
            (i/invoke w "append" "o")
            (i/invoke w "write" 10)
            (is (= "" (slurp (path f))))
            (i/invoke w "flush")
            (is (= "one\ntwo\n" (slurp (path f))))
            (i/invoke w "write" "漢😀")
            (i/invoke w "close")
            (is (= "one\ntwo\n漢😀" (slurp (path f))))
            (is (= ["java.io.IOException" "Stream closed"] (thrown (fn [] (i/invoke w "write" "x")))))))
        (testing "a new writer truncates; :append true appends"
          (with-open [w (io/writer f)] (i/invoke w "write" "x"))
          (is (= "x" (slurp (path f))))
          (with-open [w (io/writer (path f) :append true)] (i/invoke w "write" "y"))
          (is (= "xy" (slurp (path f)))))
        (testing "more than a buffer reaches the file whole"
          (let [t (lines-text 3000)]
            (with-open [w (io/writer f)] (doseq [l (str/split-lines t)] (i/invoke w "write" l) (i/invoke w "newLine")))
            (is (= t (slurp (path f))))))))))

;; ── the directions: value equality, then the per-line bar ─────────────────────────────────────────────────────────
(deftest directions
  (let [f (tmp-file) g (tmp-file)
        texts (atom {})
        text (fn [n] (or (get @texts n) (let [t (lines-text n)] (swap! texts assoc n t) t)))
        files (atom {})
        file-of (fn [n] (or (get @files n)
                            (let [h (java.io.File/createTempFile "d2in" ".txt")]
                              (spit (path h) (text n))
                              (swap! files assoc n h)
                              h)))
        vecs (atom {})
        lines-of (fn [n] (or (get @vecs n) (let [v (atom (str/split-lines (text n)))] (swap! vecs assoc n v) v)))]
    (if (nil? f)
      (println "SKIP directions: no writable /tmp in the working directory")
      (let [d2d (fn [n] (with-open [r (io/reader (file-of n)) w (io/writer g)]
                          (doseq [l (line-seq r)] (.write w l) (.newLine w))))
            d2i (fn [n] (with-open [r (io/reader (file-of n))] (doseq [l (line-seq r)] (println l))))
            i2i (fn [n] (with-in-str (text n) (loop [] (let [l (read-line)] (when l (println l) (recur))))))
            i2d (fn [n] (with-in-str (text n)
                          (with-open [w (io/writer g)]
                            (loop [] (let [l (read-line)] (when l (.write w l) (.newLine w) (recur)))))))
            ca (atom 0)
            i2a (fn [n] (with-in-str (text n) (loop [] (let [l (read-line)] (when l (swap! ca + (count l)) (recur))))))
            cb (atom 0)
            a2a (fn [n] (doseq [x @(lines-of n)] (swap! cb + (count x))))
            a2d (fn [n] (with-open [w (io/writer g)] (doseq [l @(lines-of n)] (.write w l) (.newLine w))))]
        (testing "every direction carries the text whole"
          (d2d 300) (is (= (text 300) (slurp (path g))))
          (is (= (text 300) (with-out-str (d2i 300))))
          (is (= (text 300) (with-out-str (i2i 300))))
          (i2d 300) (is (= (text 300) (slurp (path g))))
          (reset! ca 0) (i2a 300) (is (= (- (count (text 300)) 300) @ca))
          (reset! cb 0) (a2a 300) (is (= (- (count (text 300)) 300) @cb))
          (a2d 300) (is (= (text 300) (slurp (path g)))))
        (let [bar (fn [nm f limit]
                    (let [n (per-line f)]
                      (println "D2-PER-LINE" nm n "bar" limit)
                      (is (< n limit) (str nm ": " n " B a line, bar " limit))))]
          (testing "disk -> disk (line-seq over io/reader, .write / .newLine to io/writer)"
            (bar "disk->disk" d2d DISK-DISK))
          (testing "disk -> io (line-seq over io/reader, println; *out* a StringWriter)"
            (bar "disk->io" (fn [n] (with-out-str (d2i n))) DISK-IO))
          (testing "io -> io (read-line, println; *in* and *out* string streams)"
            (bar "io->io" (fn [n] (with-out-str (i2i n))) IO-IO))
          (testing "io -> disk (read-line, .write / .newLine to io/writer)"
            (bar "io->disk" i2d IO-DISK))
          (testing "io -> atom (read-line, swap! + count)"
            (bar "io->atom" i2a IO-ATOM))
          (testing "atom -> atom (doseq over an atom's lines, swap! + count)"
            (bar "atom->atom" a2a ATOM-ATOM))
          (testing "atom -> disk (doseq over an atom's lines, .write / .newLine to io/writer)"
            (bar "atom->disk" a2d ATOM-DISK)))))))
