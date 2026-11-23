;; vs-test-timeout: 1500
(ns d2-line-source-test
  "Lane D2 unit 2 (2026-11-23): a `(line-seq x)` that is only reduced — the collection of reduce, transduce, into, run!
   or a one-binding doseq — is the reader's own walk (analyzer.vs THE LINE SOURCE → vs.interop/line-source → core.vs
   kind 8): every answer Clojure's, and a line costs its string. And a keyword `get` is one probe over one key mint.
   THE UNIT GATE OF THE LANDING THAT CARRIES THEM: the rewrite is the compiler's and the source is vs.core's / vs.interop's,
   so this file reads its bars on a pair linked from those records, not on 9556c54e (where the answers hold and the bars
   do not). File-backed half: cd \"$(mktemp -d)\" && mkdir tmp && <worktree>/bin/vs test d2_line_source"
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.java.io :as io]
            [clojure.string :as str]
            [vs.interop :as i]
            [vs.memstat :as m]))

(defn- alloc-of [thunk]
  (m/lap!)
  (let [r (thunk)
        [a _] (m/lap-bytes (m/lap!))]
    [r a]))

(defn- per-line [f]
  (f 1000)
  (let [[_ a1] (alloc-of (fn [] (f 1000)))
        [_ a2] (alloc-of (fn [] (f 2000)))]
    (quot (- a2 a1) 1000)))

(defn- lines-text [n] (apply str (map (fn [k] (str "line-" (+ 1000000000 k) "\n")) (range n))))   ;; 16 B a line

(deftest reduced-line-seqs-answer-as-clojure
  (testing "reduce, both arities, empty input, a reduced answer, and the reader left where Clojure leaves it"
    (is (= ["a" "b" "" "d"] (with-in-str "a\nb\n\nd" (reduce (fn [acc l] (conj acc l)) [] (line-seq *in*)))))
    (is (= "a|b||d" (with-in-str "a\nb\n\nd" (reduce (fn [acc l] (str acc "|" l)) (line-seq *in*)))))
    (is (= [] (with-in-str "" (reduce conj [] (line-seq *in*)))))
    (is (= 0 (with-in-str "" (reduce + (line-seq *in*)))))
    (is (= "x" (with-in-str "x" (reduce (fn [a b] [a b]) (line-seq *in*)))))
    (is (= [["a"] "c"] (with-in-str "a\nb\nc"
                         [(reduce (fn [acc l] (if (= l "b") (reduced acc) (conj acc l))) [] (line-seq *in*)) (read-line)])))
    (is (= ["a" "bb"] (with-in-str "a\r\nbb\r\n" (reduce conj [] (line-seq *in*)))))
    (is (= ["é漢" "😀"] (with-in-str "é漢\n😀" (reduce conj [] (line-seq *in*))))))
  (testing "transduce, into, run!, doseq"
    (is (= 6 (with-in-str "a\nbb\nccc" (transduce (map count) + 0 (line-seq *in*)))))
    (is (= ["bb"] (with-in-str "a\nbb\nccc" (transduce (comp (filter #(> (count %) 1)) (take 1)) conj [] (line-seq *in*)))))
    (is (= ["a" "bb" "ccc"] (with-in-str "a\nbb\nccc" (into [] (line-seq *in*)))))
    (is (= [:x "a" "bb"] (with-in-str "a\nbb" (into [:x] (line-seq *in*)))))
    (is (= #{1 2 3} (with-in-str "a\nbb\nccc" (into #{} (map count) (line-seq *in*)))))
    (is (= "a\nbb\nccc\n" (with-in-str "a\nbb\nccc" (with-out-str (run! println (line-seq *in*))))))
    (is (= "a /bb /ccc /" (with-in-str "a\nbb\nccc" (with-out-str (doseq [l (line-seq *in*)] (print l "") (print "/"))))))
    (is (nil? (with-in-str "a" (doseq [l (line-seq *in*)] l)))))
  (testing "where the seq is named, or line-seq is not the core's, nothing changes"
    (is (= [["a" "b"] "a"] (with-in-str "a\nb" (let [s (line-seq *in*)] [(reduce conj [] s) (first s)]))))
    (is (= ["shadow"] (with-in-str "a\nb" (let [line-seq (fn [r] ["shadow"])] (reduce conj [] (line-seq *in*))))))
    (is (= "2 14 3" (with-in-str "1 2\n3 4"
                      (with-out-str (doseq [[x y] (map #(str/split % #" ") (line-seq *in*))] (print y x)))))))
  (let [f (try (java.io.File/createTempFile "d2ls" ".txt") (catch :default e nil))]
    (if (nil? f)
      (println "SKIP the file half: no writable /tmp in the working directory")
      (testing "a file's BufferedReader in its text mode, and one that leaves it mid-reduce"
        (spit (i/invoke f "getPath") "one\ntwo\nthree\nfour")
        (is (= ["one" "two" "three" "four"] (with-open [r (io/reader f)] (reduce conj [] (line-seq r)))))
        (is (= 15 (with-open [r (io/reader f)] (transduce (map count) + (line-seq r)))))
        (is (= ["one" 116 "wo" "three" "four"]
               (with-open [r (io/reader f)]
                 (reduce (fn [acc l] (if (= l "one") (conj acc l (i/invoke r "read")) (conj acc l))) [] (line-seq r)))))))))

(deftest keyword-get-one-probe
  (testing "every key kind answers as before"
    (is (= [1 nil 9 :x 3 :v 1 4 2 5]
           [(get {:a 1 :b 2} :a) (get {:a 1} :z) (get {:a 1} :z 9) (get {1 :x} 1) (get {nil 3} nil) (get {[1 2] :v} [1 2])
            (get {"s" 1} "s") (get {true 4} true) (:b {:a 1 :b 2}) ({:a 5} :a)])))
  ;; MEASURED before (pair 9556c54e): 608 B a hit (the inline arm's contains? then get, two key mints), rt-hm-get3's one
  ;; mint 288 B; the bar is the one mint's
  (testing "a keyword get mints its key once"
    (let [mp {:fm "p" :n 0 :sz 8192 :closed false}
          g (fn [n] (loop [k 0] (when (< k n) (get mp :fm) (recur (inc k)))))]
      (is (< (per-line g) 320)))))

;; MEASURED (pair 9556c54e, the same loop compiled in a program — the kind-8 reducer's body over vs.core/prog-h-read-line):
;; 95 B a line, against (reduce f 0 (line-seq *in*)) 2,229 B on the pair. The bar: the line string and its loop, under 400
(deftest line-source-allocates-a-line
  (let [t (lines-text 3000)
        rd (fn [n] (with-in-str (subs t 0 (* 16 n)) (reduce (fn [k l] (inc k)) 0 (line-seq *in*))))
        ds (fn [n] (with-in-str (subs t 0 (* 16 n)) (doseq [l (line-seq *in*)] l)))]
    (is (= 1000 (rd 1000)))
    (let [a (per-line rd) b (per-line ds)]
      (println "D2-PER-LINE reduce-line-seq" a "doseq-line-seq" b)
      (is (< a 400))
      (is (< b 400)))))
