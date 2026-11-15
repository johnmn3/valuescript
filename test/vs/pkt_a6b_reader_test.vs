(ns pkt-a6b-reader-test
  "UP1 packet A6b — the character reader chain over strings: java.io.StringReader and java.io.BufferedReader (the
   JDK's buffering, mark / reset and readLine algorithms). The io / reader mark and reset rows (c6680-c6688) are the
   first deftest's expectations, over a StringReader where those rows read a temp file."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.io.StringReader]
            [java.io.BufferedReader]))

(defn- br [s] (i/construct "java.io.BufferedReader" (i/construct "java.io.StringReader" s)))
(defn- rd [r] (i/invoke r "read"))
(defn- ch [r] (char (rd r)))
(defn- mk [r n] (i/invoke r "mark" n))
(defn- rs [r] (i/invoke r "reset"))
(defn- msg [f] (try (f) "no throw" (catch :default e (ex-message e))))

(deftest mark-and-reset-rows
  (testing "reset replays what was read since the mark, twice over (c6680)"
    (is (= [\a \b \b \c \b \c \d \e \f -1]   ;; (char n) is a char (UP1 A1)
           (let [r (br "abcdef")]
             (let [a (ch r) _ (mk r 1) b (ch r) _ (rs r) b2 (ch r) c (ch r) _ (rs r)
                   b3 (ch r) c2 (ch r) d (ch r) e (ch r) g (ch r) end (rd r)]
               [a b b2 c b3 c2 d e g end])))))
  (testing "a peek loop terminates at EOF (c6681)"
    (is (= [6 "abcdef"]
           (let [r (br "abcdef")]
             (loop [n 0 acc ""]
               (mk r 1)
               (let [p (rd r)]
                 (rs r)
                 (let [c (rd r)]
                   (if (= c -1) [n acc] (if (= p c) (recur (inc n) (str acc (char c))) [:peek-mismatch p c])))))))))
  (testing "the LF owed to a CR-ended readLine is saved with the mark (c6682)"
    (is (= ["a" \b \b -1]
           (let [r (br "a\r\nb")]
             (let [l (i/invoke r "readLine") _ (mk r 4) b (ch r) _ (rs r) b2 (ch r) end (rd r)] [l b b2 end])))))
  (testing "reset with no mark (c6684), markSupported (c6685)"
    (is (= "Stream not marked" (msg (fn [] (rs (br "abc"))))))
    (is (= true (i/instance-of? "java.io.IOException" (try (rs (br "abc")) (catch :default e e)))))
    (is (= true (i/invoke (br "abc") "markSupported"))))
  (testing "reading past what a mark keeps drops the mark, and the reader keeps going (c6686, c6687)"
    (let [text (str (apply str (repeat 9000 "x")) "END")]
      (is (= [\x \x 809 "Mark invalid"]
             (let [r (br text)]
               (mk r 1)
               (dotimes [_ 8192] (rd r))
               (let [a (ch r) b (ch r) n (loop [n 0] (if (= -1 (rd r)) n (recur (inc n)))) m (msg (fn [] (rs r)))]
                 [a b n m]))))
      (is (= [\x \x]
             (let [r (br text)]
               (mk r 1)
               (dotimes [_ 8193] (rd r))
               (mk r 4)
               (let [b (ch r)] (rs r) [b (ch r)]))))))
  (testing "the same over a StringReader (c6688)"
    (is (= [\a \b \b \c]
           (let [r (br "abc")] (let [a (ch r) _ (mk r 1) b (ch r) _ (rs r) b2 (ch r) c (ch r)] [a b b2 c]))))))

(deftest buffered-reader
  (testing "readLine takes \\n, \\r\\n and \\r, and answers nil at the end"
    (is (= ["one" "two" "three" "four" nil]
           (let [r (br "one\ntwo\r\nthree\rfour")] (mapv (fn [_] (i/invoke r "readLine")) (range 5))))))
  (testing "lines, skip, ready, non-ASCII characters"
    (is (= ["x" "y"] (vec (i/invoke (br "x\ny\n") "lines"))))
    (is (= [2 \l true "lo wörld"]
           (let [r (br "héllo wörld")] [(i/invoke r "skip" 2) (ch r) (i/invoke r "ready") (i/invoke r "readLine")]))))
  (testing "a closed reader refuses"
    (let [r (br "abc")]
      (i/invoke r "close")
      (is (= "Stream closed" (msg (fn [] (rd r)))))))
  (testing "a non-positive buffer size, a negative mark limit"
    (is (= "Buffer size <= 0" (msg (fn [] (i/construct "java.io.BufferedReader" (i/construct "java.io.StringReader" "") 0)))))
    (is (= "Read-ahead limit < 0" (msg (fn [] (mk (br "a") -1)))))))

(deftest string-reader
  (testing "mark and reset, reset to the start without a mark, skip both ways"
    (let [r (i/construct "java.io.StringReader" "héllo")]
      (is (= [104 233] [(rd r) (rd r)]))
      (i/invoke r "reset")
      (is (= 104 (rd r)))
      (is (= 2 (i/invoke r "skip" 2)))
      (is (= -2 (i/invoke r "skip" -2)))
      (is (= 233 (rd r)))
      (is (= true (i/invoke r "ready")))
      (i/invoke r "close")
      (is (= "Stream closed" (msg (fn [] (i/invoke r "ready")))))))
  (testing "a Reader's skip and transferTo over the chain"
    (let [r (i/construct "java.io.StringReader" "abcdef")]
      (is (= 3 (i/invoke r "skip" 3)))
      (is (= "def" (java.io.Reader/-read-all r))))))
