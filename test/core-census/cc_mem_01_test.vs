;; CC-MEM-01 — `file-bytes` reads a whole file as bytes.
;;
;; Severity: missing (gap doc §12-D; 0f37cf564:GAP-CORE-CENSUS.md §D).
;; Setup: fixture file `fixtures/hello.bin` containing bytes 68 65 6c 6c 6f ("hello").
;; Steps: (file-bytes "fixtures/hello.bin") → 5-element byte collection [104 101 108 108 111];
;;   empty file → empty collection; missing path → throws.
;; Expected (VSv1): synchronous whole-file read
;;   (1b37d45e:src/vs/runtime.js:6200: `(path) => _readFileSync(String(path))`).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `file-bytes`.
;;   (`file-size` exists in mmap.vs; `file-mmap` was renamed to vs.mmap/map-file!, CC-REN-10.)
(ns cc-mem-01-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- fixture
  "Resolve fixtures/hello.bin whether `vs test` runs from vs/ or the repo root."
  [name]
  (let [candidates [(str "test/core-census/fixtures/" name)
                    (str "vs/test/core-census/fixtures/" name)]]
    (or (some (fn [p] (try (slurp p) p (catch :default _ nil))) candidates)
        (throw (ex-info "fixture not found" {:name name})))))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest file-bytes-reads-whole-file
  (testing "reads the 5 fixture bytes exactly"
    (let [bs (file-bytes (fixture "hello.bin"))]
      (is (= 5 (count bs)))
      (is (= [104 101 108 108 111] (vec bs)))))
  (testing "empty file → empty collection"
    (is (empty? (file-bytes (fixture "empty.bin")))))
  (testing "missing path → throws"
    (is (not= :returned (caught (fn [] (file-bytes "fixtures/no-such-file.bin")))))))
