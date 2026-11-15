(ns veil.tabs-test
  "Phase 20 gate tests for veil.app.tabs." {:vs/lang true}
  (:require [clojure.test :refer [deftest testing is]]
            [veil.app.tabs :as tabs]))

;; ── empty-tab-state ────────────────────────────────────────────────

(deftest empty-state
  (testing "empty-tab-state returns empty tabs and active 0"
    (let [ts (tabs/empty-tab-state)]
      (is (= [] (:tabs ts)))
      (is (= 0 (:active ts))))))

;; ── add-tab ────────────────────────────────────────────────────────

(deftest add-tab-creates-tab
  (testing "add-tab creates a new tab"
    (let [ts (tabs/add-tab (tabs/empty-tab-state) "src/main.vs" "(ns main)")]
      (is (= 1 (count (:tabs ts))))
      (is (= 0 (:active ts)))
      (is (= "src/main.vs" (:file (first (:tabs ts)))))
      (is (= "(ns main)" (:doc (first (:tabs ts)))))
      (is (= false (:dirty (first (:tabs ts))))))))

(deftest add-tab-second-file
  (testing "add-tab with two files"
    (let [ts0 (tabs/empty-tab-state)
          ts1 (tabs/add-tab ts0 "a.vs" "aaa")
          ts2 (tabs/add-tab ts1 "b.vs" "bbb")]
      (is (= 2 (count (:tabs ts2))))
      (is (= 1 (:active ts2)))
      (is (= "b.vs" (:file (nth (:tabs ts2) 1)))))))

(deftest add-tab-existing-switches
  (testing "add-tab for existing file switches to it"
    (let [ts0 (tabs/empty-tab-state)
          ts1 (tabs/add-tab ts0 "a.vs" "aaa")
          ts2 (tabs/add-tab ts1 "b.vs" "bbb")
          ts3 (tabs/add-tab ts2 "a.vs" "aaa")]
      (is (= 2 (count (:tabs ts3))))
      (is (= 0 (:active ts3))))))

;; ── find-tab ───────────────────────────────────────────────────────

(deftest find-tab-found
  (testing "find-tab finds existing tab"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b"))]
      (is (= 0 (tabs/find-tab ts "a.vs")))
      (is (= 1 (tabs/find-tab ts "b.vs"))))))

(deftest find-tab-not-found
  (testing "find-tab returns -1 for missing file"
    (let [ts (tabs/add-tab (tabs/empty-tab-state) "a.vs" "a")]
      (is (= -1 (tabs/find-tab ts "z.vs"))))))

;; ── close-tab ──────────────────────────────────────────────────────

(deftest close-tab-removes
  (testing "close-tab removes tab"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b")
                 (tabs/close-tab 0))]
      (is (= 1 (count (:tabs ts))))
      (is (= "b.vs" (:file (first (:tabs ts))))))))

(deftest close-tab-last-leaves-empty
  (testing "close-tab on last tab leaves empty"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/close-tab 0))]
      (is (= 0 (count (:tabs ts)))))))

(deftest close-tab-adjusts-active
  (testing "close-tab before active adjusts index"
    (let [ts0 (-> (tabs/empty-tab-state)
                  (tabs/add-tab "a.vs" "a")
                  (tabs/add-tab "b.vs" "b")
                  (tabs/add-tab "c.vs" "c"))
          ;; active is 2 (c.vs). Close tab 0 (a.vs).
          ts1 (tabs/close-tab ts0 0)]
      (is (= 2 (count (:tabs ts1))))
      (is (= 1 (:active ts1)))
      (is (= "c.vs" (:file (nth (:tabs ts1) 1)))))))

(deftest close-tab-active-clamps
  (testing "close active tab clamps to last"
    (let [ts0 (-> (tabs/empty-tab-state)
                  (tabs/add-tab "a.vs" "a")
                  (tabs/add-tab "b.vs" "b"))
          ;; active is 1 (b.vs). Close tab 1.
          ts1 (tabs/close-tab ts0 1)]
      (is (= 1 (count (:tabs ts1))))
      (is (= 0 (:active ts1)))
      (is (= "a.vs" (:file (first (:tabs ts1))))))))

;; ── switch-tab ─────────────────────────────────────────────────────

(deftest switch-tab-changes-active
  (testing "switch-tab changes active index"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b")
                 (tabs/switch-tab 0))]
      (is (= 0 (:active ts))))))

(deftest switch-tab-out-of-range
  (testing "switch-tab ignores out-of-range index"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/switch-tab 5))]
      (is (= 0 (:active ts))))))

;; ── next-tab / prev-tab ───────────────────────────────────────────

(deftest next-tab-cycles
  (testing "next-tab cycles forward"
    (let [ts0 (-> (tabs/empty-tab-state)
                  (tabs/add-tab "a.vs" "a")
                  (tabs/add-tab "b.vs" "b")
                  (tabs/add-tab "c.vs" "c")
                  (tabs/switch-tab 0))
          ts1 (tabs/next-tab ts0)
          ts2 (tabs/next-tab ts1)
          ts3 (tabs/next-tab ts2)]
      (is (= 1 (:active ts1)))
      (is (= 2 (:active ts2)))
      (is (= 0 (:active ts3))))))

(deftest prev-tab-cycles
  (testing "prev-tab cycles backward"
    (let [ts0 (-> (tabs/empty-tab-state)
                  (tabs/add-tab "a.vs" "a")
                  (tabs/add-tab "b.vs" "b")
                  (tabs/add-tab "c.vs" "c")
                  (tabs/switch-tab 0))
          ts1 (tabs/prev-tab ts0)]
      (is (= 2 (:active ts1))))))

(deftest next-tab-single-tab-noop
  (testing "next-tab with single tab is noop"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/next-tab))]
      (is (= 0 (:active ts))))))

;; ── update-active-tab ──────────────────────────────────────────────

(deftest update-active-tab-merges
  (testing "update-active-tab merges updates"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/update-active-tab {:cursor 42 :dirty true}))]
      (is (= 42 (:cursor (first (:tabs ts)))))
      (is (= true (:dirty (first (:tabs ts))))))))

;; ── active-tab ─────────────────────────────────────────────────────

(deftest active-tab-returns-tab
  (testing "active-tab returns the active tab map"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "aaa")
                 (tabs/add-tab "b.vs" "bbb"))
          tab (tabs/active-tab ts)]
      (is (= "b.vs" (:file tab)))
      (is (= "bbb" (:doc tab))))))

(deftest active-tab-empty-returns-nil
  (testing "active-tab on empty state returns nil"
    (is (nil? (tabs/active-tab (tabs/empty-tab-state))))))

;; ── tab-count ──────────────────────────────────────────────────────

(deftest tab-count-correct
  (testing "tab-count returns number of tabs"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b"))]
      (is (= 2 (tabs/tab-count ts))))))

;; ── close-all-tabs ─────────────────────────────────────────────────

(deftest close-all-tabs-empties
  (testing "close-all-tabs returns empty state"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b")
                 (tabs/close-all-tabs))]
      (is (= 0 (count (:tabs ts))))
      (is (= 0 (:active ts))))))

;; ── close-other-tabs ───────────────────────────────────────────────

(deftest close-other-tabs-keeps-one
  (testing "close-other-tabs keeps only the specified tab"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b")
                 (tabs/add-tab "c.vs" "c")
                 (tabs/close-other-tabs 1))]
      (is (= 1 (count (:tabs ts))))
      (is (= "b.vs" (:file (first (:tabs ts)))))
      (is (= 0 (:active ts))))))

;; ── close-tabs-to-right ────────────────────────────────────────────

(deftest close-tabs-to-right-removes-right
  (testing "close-tabs-to-right removes tabs after index"
    (let [ts (-> (tabs/empty-tab-state)
                 (tabs/add-tab "a.vs" "a")
                 (tabs/add-tab "b.vs" "b")
                 (tabs/add-tab "c.vs" "c")
                 (tabs/switch-tab 0)
                 (tabs/close-tabs-to-right 0))]
      (is (= 1 (count (:tabs ts))))
      (is (= "a.vs" (:file (first (:tabs ts))))))))
