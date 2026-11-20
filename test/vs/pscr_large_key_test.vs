;; pscr_large_key_test.vs — K3 pin for the large-key promoted map (the kernel half's open item 1, the verifier's FIX 1;
;; measured on the candidate pair 0bb72c9e8afa8bd0 as probes/pscrmin.vs): 50 distinct 8,000-byte keys added to one PSCR
;; frame — one run, no overflow, no reuse — ADDED, FINISHED, then (count m) trapped rc 134 reading 0xffffffff.
;;
;; THE PRODUCER (program_runtime.vs at 51fe31044cfc6): $k7tokey keyed a string of up to 8,192 canonical bytes INLINE —
;; $str_key → kmap.vs tks, [1][text] copied into the HAMT node — and pscr_promote_core keyed every record the same way;
;; but hamt.vs node_class builds no node past 65,535 B, and an inline entry costs 16 (hash) + 8 + klen + 64 (the value
;; slot): nine entries of 8,001 B need 73 KB. A node that collects nine same-level singleton keys of 8,000 B cannot be
;; built — hm_build_entries' _hb_node answers -1, its assoc-chain fallback's hm_assoc_off answers the negative sentinel —
;; and promotion handed that sentinel back as the map. The generic path met the same bound: the incremental (assoc m k v)
;; chain of 50 such keys threw slab_full "a map" at n = 50, 200 and 900 (the root collects ~11 singletons as it grows);
;; promotion at n = 200 passed only because the bulk builder makes the final shape (~6 entries per level-1 node).
;; THE FIX: a text keys inline only while a node of 32 such entries fits the bound — 1,950 canonical bytes ($str_key_long:
;; 269 + 32 · (88 + 1,951) = 65,517 ≤ 65,535) — else by content ([4][sha32], kmap.vs tkr), the codec K6 gave texts past
;; 8,192; promotion keys each record by the same line ($pscr_key_leaf), so a promoted map and `get` agree and `keys`
;; answers the interned text; the frame itself stores any key to 8,192 bytes ($pscr_key_over).
;;
;; THE PINS: the pscrmin shape (count 50, every key found, the first key read back at its length); the same 50 keys
;; through the generic assoc chain; and both sides of the line — 300 keys of 1,950 B (inline) and 300 of 1,951 B (content)
;; through both paths.
;; vs-test-timeout: 300
(ns pscr-large-key-test
  (:require [clojure.test :refer [deftest is testing]]))

;; the uniform one-Long tuple's shape: one int64 field (code 5)
(def shape1 (vs.core/rt-shape-register "a:5" ["a"] [5]))
;; open! [nf shape flags spec-lo spec-hi]: nf 1, combiner byte 1 (checked +) for field 0
(defn open1 [] (vs.ThreadUnsafePscr/open! 1 shape1 0 1 0))
;; stage field 0, then add!: 0 = stored, 2 = deopt
(defn add1! [tab k v]
  (vs.ThreadUnsafePscr/stage! tab 0 v)
  (vs.ThreadUnsafePscr/add! tab k))

;; key i of klen bytes: a prefix of klen - 4 'k's and a 4-digit suffix
(defn prefix-of [klen] (apply str (repeat (- klen 4) "k")))
(defn key-of [prefix i] (str prefix (+ 1000 i)))

;; n keys of klen bytes through one frame, each added once with 1: [deopts count hits]
(defn pscr-round [n klen]
  (let [prefix (prefix-of klen)
        tab (open1)
        deopts (loop [i 0 d 0] (if (< i n) (recur (inc i) (if (= 0 (add1! tab (key-of prefix i) 1)) d (inc d))) d))
        m (vs.ThreadUnsafePscr/finish! tab 2)]
    [deopts (count m) (loop [i 0 ok 0] (if (< i n) (recur (inc i) (if (= [1] (get m (key-of prefix i))) (inc ok) ok)) ok))]))

;; the same keys through the generic assoc chain, key i -> i: [count hits]
(defn generic-round [n klen]
  (let [prefix (prefix-of klen)
        m (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (key-of prefix i) i)) m))]
    [(count m) (loop [i 0 ok 0] (if (< i n) (recur (inc i) (if (= i (get m (key-of prefix i))) (inc ok) ok)) ok))]))

;; exactly probes/pscrmin.vs: 50 x 8,000 B, one run, (count m) after finish!
(deftest promoted-map-large-keys
  (let [prefix (prefix-of 8000)
        tab (open1)]
    (is (not= 0 tab) "the frame opens")
    (is (= 8000 (count (key-of prefix 0))))
    (loop [i 0] (when (< i 50) (add1! tab (key-of prefix i) 1) (recur (inc i))))
    (let [m (vs.ThreadUnsafePscr/finish! tab 2)]
      (is (= 50 (count m)) "50 distinct 8,000-byte keys promote to 50 entries")
      (is (= 50 (loop [i 0 ok 0] (if (< i 50) (recur (inc i) (if (= [1] (get m (key-of prefix i))) (inc ok) ok)) ok)))
          "every key is found by a fresh string of its bytes (the content key)")
      (is (= 8000 (count (first (keys m)))) "a key reads back as its interned text"))))

(deftest generic-map-large-keys
  (is (= [50 50] (generic-round 50 8000)) "the assoc chain holds 50 keys of 8,000 B (content keys)"))

(deftest the-inline-line
  (testing "1,950 canonical bytes: the last inline size — 32 such entries fit one node"
    (is (= [0 300 300] (pscr-round 300 1950)))
    (is (= [300 300] (generic-round 300 1950))))
  (testing "1,951 canonical bytes: keyed by content"
    (is (= [0 300 300] (pscr-round 300 1951)))
    (is (= [300 300] (generic-round 300 1951)))))
