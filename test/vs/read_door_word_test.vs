(ns read-door-word-test
  "The reads that take a slot without the page's checks (program_runtime.vs) first ask whether the slab holds a region without
   a page: header cell NO_PAGE_ANY_OFF, 8704 (header-map.vs). Word 176 heads the list of regions given back, which holds no
   window and no large block since that cell exists. Read here from the encoded bodies the pair is linked from."
  (:require [clojure.test :refer [deftest is]]))

(defn body "the bytes of one encoded body, as numbers from -128" [f]
  (vec (java.nio.file.Files/readAllBytes
        (java.nio.file.Path/of "records/vs.kernel.wasm.program-runtime" (into-array String [f "k1.body"])))))

;; i32.const <word> · i32.atomic.load align 4, offset 0
(def asks-8704 [0x41 -0x80 -0x3c 0x00 -0x02 0x10 0x02 0x00])
(def asks-176 [0x41 -0x50 0x01 -0x02 0x10 0x02 0x00])
(defn asks? [f word] (boolean (some (fn [w] (= w word)) (partition (count word) 1 (body f)))))

(def readers ["pm_get_door" "kw_walk" "get_long" "pm_nth_ix" "vnth_fast" "slot_fast"])

(deftest the-raw-reads-ask-the-cell-of-regions-without-a-page
  (is (= readers (filterv (fn [f] (asks? f asks-8704)) readers)))
  (is (= [] (filterv (fn [f] (asks? f asks-176)) readers))))
