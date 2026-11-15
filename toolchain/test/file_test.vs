(ns file-test
  "The file capability of a compiled program (vs.file, vs/docs/abi.md): what a program writes it reads
   back byte for byte, and a file it cannot read or write is a named error. The test writes into the directory its run
   preopens, so it runs from a scratch directory:

     cd \"$(mktemp -d)\" && VS_TEST_DIR=<repo>/vs/toolchain/test bash <repo>/vs/scripts/vs-wasm-leg --cli test -v"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.file :as file]))

(defn- round-trip [path s]
  (file/write-file path s)
  (file/read-file path))

(defn- bytes-of [s]
  (vec (map (fn [i] (.charCodeAt s i)) (range (.-length s)))))   ;; the bytes of s

(defn- error-of [f]
  (try (f) nil (catch Exception e e)))

(deftest text
  (testing "text and an empty file read back as written"
    (is (= "hello\nworld\n" (round-trip "file-test-text.txt" "hello\nworld\n")))
    (is (= "" (round-trip "file-test-empty.txt" "")))
    (is (= 0 (count (file/read-file "file-test-empty.txt")))))
  (testing "a leading / names the same file"
    (file/write-file "/file-test-root.txt" "root")
    (is (= "root" (file/read-file "file-test-root.txt")))))

(deftest bytes
  (testing "NUL and multi-byte UTF-8 are bytes (.-length / .substring the byte view; count / subs read chars, UP1 A1)"
    (let [s (str "a" (char 0) "b" "é€")
          r (round-trip "file-test-bytes.bin" s)]
      (is (= s r))
      (is (= 8 (.-length r)))
      (is (= 5 (count r)))
      (is (= [97 0 98 195 169 226 130 172] (bytes-of r)))))
  (testing "a character cut between its bytes and joined back is the same bytes"
    (let [r   (file/read-file "file-test-bytes.bin")
          cut (str (.substring r 0 4) (.substring r 4))]
      (file/write-file "file-test-cut.bin" cut)
      (is (= r (file/read-file "file-test-cut.bin")))))
  (testing "a lone continuation byte is written and read as one byte"
    (let [r (round-trip "file-test-lone.bin" (.substring "é" 1))]
      (is (= [169] (bytes-of r))))))

(deftest errors
  (testing "a missing file is a named error carrying its path"
    (let [e (error-of (fn [] (file/read-file "file-test-missing.bin")))]
      (is (= "read-file: cannot read file-test-missing.bin" (ex-message e)))
      (is (= {:path "file-test-missing.bin"} (ex-data e)))))
  (testing "a directory is not a file, read or written"
    (is (= "read-file: cannot read ." (ex-message (error-of (fn [] (file/read-file "."))))))
    (is (= "write-file: cannot write ." (ex-message (error-of (fn [] (file/write-file "." "x")))))))
  (testing "a path outside the preopened directory is refused"
    (is (= "read-file: cannot read ../file-test-outside.bin"
           (ex-message (error-of (fn [] (file/read-file "../file-test-outside.bin"))))))
    (is (= "write-file: cannot write ../file-test-outside.bin"
           (ex-message (error-of (fn [] (file/write-file "../file-test-outside.bin" "x"))))))))
