(ns tab-switch-leak-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Regression test for the 4-tab lockup (Oct 10, 2026).
;;
;; Root cause: the `aretire` function skipped the retire when old == m
;; (escape mark). Since Veil derefs on every render, the mark was always
;; set, so the retire never ran. Every tab switch leaked the old state.
;;
;; This test simulates tab switching: a state atom holding a file tree
;; (shared across swaps) plus per-tab docs. After many switches, memory
;; must stay bounded — proving the retire reclaims old versions.

(deftest tab-switch-no-leak
  (testing "repeated tab switches don't leak memory"
    (let [;; Simulate a file tree (shared, rarely changes)
          file-tree (into {} (map (fn [i] [i {:path (str "file-" i ".vs")}])
                                  (range 100)))
          ;; Tab state: file tree + 4 tabs with docs
          make-state (fn [active-tab]
                       {:file-tree file-tree
                        :tabs [{:file "a.vs" :doc "doc-a"}
                               {:file "b.vs" :doc "doc-b"}
                               {:file "c.vs" :doc "doc-c"}
                               {:file "d.vs" :doc "doc-d"}]
                        :active-tab active-tab
                        :doc (str "doc-" active-tab)})
          a (atom (make-state 0))
          before (js/kr.alloc_c15_audit)
          ;; Switch tabs 200 times (simulates user clicking between tabs)
          _ (dotimes [i 200]
              (let [next-tab (mod (inc i) 4)]
                (swap! a (fn [s]
                           (assoc s
                             :active-tab next-tab
                             :doc (str "doc-" next-tab " edited-" i))))))
          after (js/kr.alloc_c15_audit)
          allocated-bytes (- (nth after 2) (nth before 2))]
      ;; 200 tab switches should not allocate unbounded memory.
      ;; The file tree (100 entries) is shared and skipped by the diff.
      ;; Only the changed tab state is allocated/freed.
      (is (< allocated-bytes 1000000)
        (str "200 tab switches allocated " allocated-bytes " bytes; should be bounded")))))

(deftest file-tree-shared-not-traversed
  (testing "shared file tree is skipped by retire diff"
    (let [file-tree (into {} (map (fn [i] [i {:path (str "f" i)}])
                                  (range 500)))
          a (atom {:file-tree file-tree :counter 0})
          ;; Swap 100 times, only changing :counter
          ;; The file tree should be shared (same offset) and skipped
          before (js/kr.alloc_c15_audit)
          _ (dotimes [i 100]
              (swap! a assoc :counter i))
          after (js/kr.alloc_c15_audit)
          allocated-bytes (- (nth after 2) (nth before 2))]
      ;; If the retire traversed the 500-entry tree on every swap,
      ;; we'd see massive allocation. The diff should skip it.
      (is (< allocated-bytes 500000)
        (str "100 swaps with shared 500-entry tree allocated "
             allocated-bytes " bytes; tree should be skipped")))))
