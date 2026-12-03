(ns eve-disk-jlog-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.region :as vm]
            [vs.base.atom :as ed]
            [eve.jlog :as jlog]))

;; vs-test-timeout: 300 — a file of vs.base.atom's size compiles in about 130 s on the native front (eve_disk_block_test.vs,
;; MEASURED 2026-12-02 3:04 PM ET); the runner's 60 s default walls it.

;; A journaled domain (eve's persistent-atom-domain default: <base>.jlog, eve doc/jlog-redo-spec.md): this participant
;; writes every commit as eve.atom's writer does (vs.base.atom's journal section) and opens one as eve's joiner does — a
;; live domain joined as it stands, one no live process holds recovered from its log first. Each row needs a domain, so it
;; runs under vs-eve-host's doorbell with EVE_DISK_TEST_STATE an --eve-root:
;;   vs-eve-host --dir <vs>::/ --eve-root S --env EVE_DISK_TEST_STATE=S --env VS_EVE_WINDOW_MB=24 eve_disk_jlog_test.wasm
;; and under a plain `wasmtime run` (`vs test`) it holds the host contract instead (joining throws). Eve's side of the
;; same log is test/coop (the contention and round-trip scenarios reopen these domains from eve's runtimes).

(def ^:private ATOM_TABLE 6272)   ;; the root's atom table: slot s's root pointer at ATOM_TABLE + 8s

(defn- with-state
  "(f state) under EVE_DISK_TEST_STATE when vs-eve-host serves one; else the host contract."
  [f]
  (let [state (System/getenv "EVE_DISK_TEST_STATE")]
    (if (and (System/getenv "VS_EVE_DOORBELL") state)
      (f state)
      (is (thrown? Exception (ed/join! "/eve-disk-test-no-host/jlog"))
          "without vs-eve-host's doorbell a domain cannot be joined (vs.mmap throws, naming the host)"))))

(defn- deltas
  "The prefix after the newest anchor, as [kind {:slot :old :new :hash}] of each logical record."
  [log]
  (let [[_ & recs] (jlog/recovery-prefix log)]
    (mapv (fn [r] [(:kind r) (select-keys (jlog/decode-commit-body (:body r)) [:slot :old :new :hash])])
          (jlog/logical recs))))

(deftest a-journaled-domain-is-logged-and-recovered
  (with-state
    (fn [state]
      (let [base (str state "/jl-" (System/currentTimeMillis))
            d0 (ed/join! base)
            a0 (ed/named-atom d0 "j/a")]
        (ed/reset-value! a0 {:n 0})
        (testing "a domain this participant makes has no log: its commits write none"
          (is (nil? (:journal d0))))
        (ed/close! d0)
        ;; eve's log laid beside it (no anchor yet): the domain is journaled from its next open on
        (jlog/create! (str base ".jlog") {})
        (let [d1 (ed/join! base)
              log (:log (:journal d1))]
          (testing "an open no live process holds recovers from the log: a fresh ANCHOR of the root's table"
            (is (some? log) "the domain is journaled")
            (let [[anchor & recs] (jlog/recovery-prefix log)]
              (is (= jlog/K_ANCHOR (:kind anchor)))
              (is (empty? recs) "nothing after it yet")))
          (let [a (ed/named-atom d1 "j/a")
                _ (ed/reset-value! a {:n 1})
                _ (ed/reset-value! a {:n 2 :l [1 2]})
                b (ed/named-atom d1 "j/b")
                _ (ed/reset-value! b 7)
                ds (deltas log)
                aw (nth (ed/atom-block-words a) 1)
                bw (nth (ed/atom-block-words b) 1)]
            (testing "each commit a COMMIT record, keyed by the slot or by the block as (- -1 block)"
              (is (= [(:slot a) (:slot a) (:slot b) 0 (:slot b)] (mapv (comp :slot second) ds)))
              (is (every? (fn [[k _]] (= jlog/K_COMMIT k)) ds) "a redo record each: no coalesced-class allocation here")
              (is (= [-2 -1] ((juxt :old :new) (second (nth ds 2)))) "b's making: old CLAIMED, new NIL")
              (is (= (:new (second (nth ds 0))) (:old (second (nth ds 1)))) "a's commits chain old to new")
              (is (= aw (:new (second (nth ds 1)))) "a's last record names the root its +4 word holds")
              (is (= bw (:new (second (nth ds 4)))) "b's too")
              (is (= -1038975914 (:hash (second (nth ds 0)))) "a block's delta carries its name hash (FNV-1a of \"j/a\")"))
            (testing "a second process's join of the live domain recovers nothing and logs after it"
              (let [d2 (ed/join! base)]
                (try
                  (is (some? (:journal d2)))
                  (ed/update! (ed/named-atom d2 "j/b") inc)
                  (is (= 8 (ed/value b)))
                  (is (= 6 (count (deltas log))) "one record more, in the same prefix")
                  (finally (ed/close! d2)))))
            (let [reg-new (:new (second (nth ds 3)))
                  reg-old (:old (second (nth ds 3)))]
              (ed/close! d1)
              ;; a crash's loss: the registry's slot word rolled back to its root before b was registered
              (let [w (vm/map-file! (str base ".root") 8320 {})]
                (is (= reg-new (mmap/load-i32 (+ (:addr w) ATOM_TABLE))) "the registry's word as its last record left it")
                (mmap/store-i32! (+ (:addr w) ATOM_TABLE) reg-old)
                (vm/sync! (:addr w) 0)
                (vm/unmap! w))
              (let [d3 (ed/join! base)]
                (try
                  (testing "recovery folds the log over the table: the registry's word is its last record's again"
                    (is (= {:n 2 :l [1 2]} (ed/value (ed/named-atom d3 "j/a"))))
                    (is (= 8 (ed/value (ed/named-atom d3 "j/b"))) "b is found by its name: the registry was restored")
                    (is (= #{"j/a" "j/b"} (set (keys (ed/value {:domain d3 :slot 0}))))))
                  (testing "and lays a fresh ANCHOR stating each live block atom's root word (BLK1)"
                    (let [log3 (:log (:journal d3))
                          [anchor & recs] (jlog/recovery-prefix log3)
                          stated (fn [x] (let [w (ed/atom-block-words x)] [(:slot x) (nth w 1) (nth w 2)]))]
                      (is (= jlog/K_ANCHOR (:kind anchor)))
                      (is (empty? recs))
                      (is (= [(:slot a) aw -1038975914] (stated (ed/named-atom d3 "j/a"))) "a's word as its last record left it")
                      (is (= #{(stated (ed/named-atom d3 "j/a")) (stated (ed/named-atom d3 "j/b"))}
                             (set (jlog/anchor-blocks anchor))))))
                  (testing "a commit that would fill the ring past half its slots checkpoints first: a new ANCHOR"
                    (let [log3 (:log (:journal d3))
                          a0 (jlog/anchor-seq log3)
                          c (ed/named-atom d3 "j/c")
                          n (+ 8 (quot (:n log3) 2))]
                      (dotimes [i n] (ed/reset-value! c {:i i}))
                      (is (= {:i (dec n)} (ed/value c)))
                      (is (not= a0 (jlog/anchor-seq log3)) "the anchor advanced")
                      (let [[anchor & _] (jlog/recovery-prefix log3)]
                        (is (= jlog/K_ANCHOR (:kind anchor)))
                        (is (some (fn [[loc _ _]] (= loc (:slot c))) (jlog/anchor-blocks anchor))
                            "the checkpoint's ANCHOR states c's block"))))
                  (finally (ed/close! d3)))
                (let [d4 (ed/join! base)]
                  (try
                    (testing "recovered again from the checkpoint's anchor and the records after it"
                      (is (= {:i (+ 7 (quot (:n (:log (:journal d4))) 2))} (ed/value (ed/named-atom d4 "j/c"))))
                      (is (= {:n 2 :l [1 2]} (ed/value (ed/named-atom d4 "j/a"))))
                      (is (= 8 (ed/value (ed/named-atom d4 "j/b")))))
                    (finally (ed/close! d4))))))))))))
