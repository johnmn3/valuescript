;; gaps: CC-MEM-01 · constraints: C7
;;
;; C7: `file-bytes` answers the file's bytes. VSv1: `(path) => _readFileSync(String(path))`
;; (1b37d45e:src/vs/runtime.js:6200) -- a Uint8Array of the file, one unsigned byte per element, whatever the bytes
;; are. The fixture fixtures/bytes4.bin is the four bytes FF C3 00 41: FF is no UTF-8 lead byte, C3 00 is a lead
;; byte with a bad continuation, 00 a NUL and 41 ASCII -- a text decode cannot answer them as bytes.
;;
;; RED on the committed builder: the census work's row is `(mapv int (slurp path))`, the code points of a text
;; decode (CC-MEM-01 "partial").
(ns file-bytes-test
  (:require [clojure.test :refer [deftest testing is]]))

(defn fixture-path [name]
  ;; the fixtures directory, found by its text marker present.txt (vs test runs from vs/ or the repo root)
  (let [dirs ["test-xfail/core-census/fixtures/" "test/vs/core-census/fixtures/"
              "vs/test-xfail/core-census/fixtures/" "vs/test/vs/core-census/fixtures/"]
        d (some (fn [d] (try (slurp (str d "present.txt")) d (catch Exception _ nil))) dirs)]
    (if d (str d name) (throw (ex-info "fixture not found" {:name name})))))

(deftest file-bytes-answers-bytes
  (let [bs (file-bytes (fixture-path "bytes4.bin"))]
    (is (= 4 (count bs)))
    (is (= [255 195 0 65] (vec bs)))))
