(ns pkt-a6b-streams-test
  "UP1 packet A6b — the writer chain (StringWriter, BufferedWriter, OutputStreamWriter, PrintWriter), the byte
   streams (ByteArray*, Buffered*, Piped*), InputStreamReader's decoding, PushbackReader and Clojure's
   LineNumberingPushbackReader. Rows: interop / reader classes c5012-c5015, streams / pipes and stream targets
   c5861-c5865 (their stream halves)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.io.StringReader]
            [java.io.StringWriter]
            [java.io.BufferedWriter]
            [java.io.OutputStreamWriter]
            [java.io.PrintWriter]
            [java.io.ByteArrayInputStream]
            [java.io.ByteArrayOutputStream]
            [java.io.BufferedInputStream]
            [java.io.BufferedOutputStream]
            [java.io.InputStreamReader]
            [java.io.PipedInputStream]
            [java.io.PipedOutputStream]
            [java.io.PushbackReader]
            [clojure.lang.LineNumberingPushbackReader]))

(defn- new*
  ([cn] (i/construct cn))
  ([cn a] (i/construct cn a))
  ([cn a b] (i/construct cn a b))
  ([cn a b c] (i/construct cn a b c)))
(defn- call
  ([x m] (i/invoke x m))
  ([x m a] (i/invoke x m a))
  ([x m a b] (i/invoke x m a b))
  ([x m a b c] (i/invoke x m a b c)))
(defn- thrown [f] (try (f) :no-throw (catch :default e [(i/class-name-of e) (ex-message e)])))

(deftest writers
  (testing "StringWriter: write (string, code point), append (answers the writer; nil is \"null\")"
    (let [w (new* "java.io.StringWriter")]
      (call w "write" "ab")
      (call w "write" 99)
      (is (= w (call (call w "append" "d") "append" nil)))
      (is (= "abcdnull" (call w "toString")))
      (call w "close")
      (call w "write" "!")
      (is (= "abcdnull!" (call w "toString")))))
  (testing "BufferedWriter holds characters until flush"
    (let [sw (new* "java.io.StringWriter") bw (new* "java.io.BufferedWriter" sw)]
      (call bw "write" "abc")
      (call bw "newLine")
      (is (= "" (call sw "toString")))
      (call bw "flush")
      (is (= "abc\n" (call sw "toString")))
      (call bw "close")
      (is (= ["java.io.IOException" "Stream closed"] (thrown (fn [] (call bw "write" "x")))))))
  (testing "PrintWriter: print / println, nil as null, errors kept for checkError"
    (let [sw (new* "java.io.StringWriter") pw (new* "java.io.PrintWriter" sw)]
      (call pw "print" 1)
      (call pw "println" "x")
      (call pw "print" nil)
      (call pw "println")
      (is (= "1x\nnull\n" (call sw "toString")))
      (call pw "close")
      (call pw "print" "lost")
      (is (= true (call pw "checkError")))))
  (testing "OutputStreamWriter encodes; getEncoding answers the historical name"
    (let [o (new* "java.io.ByteArrayOutputStream") w (new* "java.io.OutputStreamWriter" o "UTF-8")]
      (call w "write" "hé")
      (is (= 0 (call o "size")))
      (call w "flush")
      (is (= [3 "hé" "UTF8"] [(call o "size") (call o "toString") (call w "getEncoding")]))
      (is (= ["java.io.UnsupportedEncodingException" "nope"]
             (thrown (fn [] (new* "java.io.OutputStreamWriter" o "nope"))))))))

(deftest byte-streams
  (testing "ByteArrayInputStream: read, mark / reset, available, skip"
    (let [in (new* "java.io.ByteArrayInputStream" [104 105 -1])]
      (is (= [104 3] [(call in "read") (+ 1 (call in "available"))]))
      (call in "mark" 0)
      (is (= [105 255 -1] [(call in "read") (call in "read") (call in "read")]))
      (call in "reset")
      (is (= [1 255] [(call in "skip" 1) (call in "read")]))))
  (testing "ByteArrayOutputStream: write an int, a byte string, a slice; toByteArray; reset"
    (let [o (new* "java.io.ByteArrayOutputStream")]
      (call o "write" 104)
      (call o "write" "ey")
      (call o "write" "xyz" 1 1)
      (is (= ["hey" 4 [104 101 121 121]] [(subs (call o "toString") 0 3) (call o "size") (vec (call o "toByteArray"))]))
      (call o "reset")
      (is (= 0 (call o "size")))
      (call o "write" "\u00e9")
      (is (= [-61 -87] (vec (call o "toByteArray"))))))
  (testing "BufferedInputStream supports mark / reset; BufferedOutputStream flushes on close"
    (let [in (new* "java.io.BufferedInputStream" (new* "java.io.ByteArrayInputStream" "abc"))]
      (call in "mark" 10)
      (is (= [97 98] [(call in "read") (call in "read")]))
      (call in "reset")
      (is (= [97 98 99] (vec (call in "readAllBytes")))))
    (let [o (new* "java.io.ByteArrayOutputStream") b (new* "java.io.BufferedOutputStream" o)]
      (call b "write" "data")
      (is (= 0 (call o "size")))
      (call b "close")
      (is (= "data" (call o "toString"))))))

(deftest decoding
  (testing "InputStreamReader replaces malformed UTF-8 the JDK's way (charsets / malformed UTF-8 c5880's bytes)"
    (let [r (new* "java.io.InputStreamReader" (new* "java.io.ByteArrayInputStream" [97 -64 -81 98]))]
      (is (= [97 65533 65533 98 -1] (mapv (fn [_] (call r "read")) (range 5))))))
  (testing "a BOM stays; a character split across the stream's chunks decodes whole (c5881, c5883)"
    (let [r (new* "java.io.InputStreamReader" (new* "java.io.ByteArrayInputStream" [-17 -69 -65 97]))]
      (is (= [65279 97] [(call r "read") (call r "read")])))
    (let [pad (apply str (repeat 8191 "a"))
          r (new* "java.io.InputStreamReader" (new* "java.io.ByteArrayInputStream" (str pad "éé")))
          text (java.io.Reader/-read-all r)]
      (is (= [8193 [233 233]] [(count (seq text)) (mapv int (drop 8191 (seq text)))]))))
  (testing "getEncoding, an unknown charset"
    (is (= "UTF8" (call (new* "java.io.InputStreamReader" (new* "java.io.ByteArrayInputStream" "")) "getEncoding")))
    (is (= "java.io.UnsupportedEncodingException"
           (first (thrown (fn [] (new* "java.io.InputStreamReader" (new* "java.io.ByteArrayInputStream" "") "x-nope"))))))))

(deftest pipes
  (testing "a pipe connected by connect or by the constructor streams what was written (c5861, c5862)"
    (let [in (new* "java.io.PipedInputStream") out (new* "java.io.PipedOutputStream")]
      (call in "connect" out)
      (future (try (call out "write" "Hello World") (finally (call out "close"))))
      (is (= "Hello World" (apply str (map char (call in "readAllBytes"))))))
    (let [out (new* "java.io.PipedOutputStream") in (new* "java.io.PipedInputStream" out)]
      (call out "write" "abc")
      (call out "close")
      (is (= [97 98 99 -1] (mapv (fn [_] (call in "read")) (range 4))))))
  (testing "reading a closed pipe is an IOException (c5863); unconnected ends refuse"
    (let [in (new* "java.io.PipedInputStream") out (new* "java.io.PipedOutputStream")]
      (call in "connect" out)
      (call in "close")
      (is (= ["java.io.IOException" "Pipe closed"] (thrown (fn [] (call in "read"))))))
    (is (= ["java.io.IOException" "Pipe not connected"] (thrown (fn [] (call (new* "java.io.PipedOutputStream") "write" 1)))))
    (let [in (new* "java.io.PipedInputStream") out (new* "java.io.PipedOutputStream" in)]
      (is (= ["java.io.IOException" "Already connected"] (thrown (fn [] (call in "connect" out))))))))

(deftest pushback-readers
  (let [lnpr (fn [s] (new* "clojure.lang.LineNumberingPushbackReader" (new* "java.io.StringReader" s)))
        pbr (fn [s] (new* "java.io.PushbackReader" (new* "java.io.StringReader" s)))]
    (testing "each reports its own class; LineNumberingPushbackReader is a PushbackReader, not the reverse (c5012-c5015)"
      (is (= "clojure.lang.LineNumberingPushbackReader" (i/class-name-of (lnpr "a"))))
      (is (= "java.io.PushbackReader" (i/class-name-of (pbr "a"))))
      (is (= true (i/instance-of? "java.io.PushbackReader" (lnpr "a"))))
      (is (= false (i/instance-of? "clojure.lang.LineNumberingPushbackReader" (pbr "a"))))
      (is (= true (i/instance-of? "java.io.Reader" (lnpr "a")))))
    (testing "unread puts a character back; the buffer holds one"
      (let [r (pbr "ab")]
        (is (= 97 (call r "read")))
        (call r "unread" 120)
        (is (= [120 98 -1] [(call r "read") (call r "read") (call r "read")]))
        (call r "unread" "z")
        (is (= ["java.io.IOException" "Pushback buffer overflow"] (thrown (fn [] (call r "unread" 1)))))
        (is (= ["java.io.IOException" "mark/reset not supported"] (thrown (fn [] (call r "mark" 1)))))))
    (testing "line and column numbers, readLine, atLineStart"
      (let [r (lnpr "ab\ncd\r\nef")]
        (is (= [1 97 2 "b" 2] [(call r "getLineNumber") (call r "read") (call r "getColumnNumber") (call r "readLine")
                               (call r "getLineNumber")]))
        (is (= 99 (call r "read")))
        (call r "unread" 99)
        (is (= [99 "d" true 3 "ef" nil] [(call r "read") (call r "readLine") (call r "atLineStart")
                                         (call r "getLineNumber") (call r "readLine") (call r "readLine")]))))))
