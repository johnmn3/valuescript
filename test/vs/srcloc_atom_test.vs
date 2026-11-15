;; srcloc_atom_test.vs — R14's proof for the source-location state as atoms (model-migration Act 6):
;; cell 144 is a set-once handle to an atom whose value is an immutable LOCS state; the table is a
;; persistent HAMT on the state's +16 atom, the IR-node list and the marks are persistent vectors
;; (accconj) on the +36/+32 atoms, and every change is a swap (tally_atom_cas loops that retry on a
;; loss and trap on the foreign refusal).
;;
;; Two proofs, both on the reader surface (the analyzer's own positions flow is source_loc_test's,
;; which rides the cut pair):
;;  1. behavior — recording through rt-loc-begin / read-string-all / rt-loc-of / srcClear reads back
;;     exactly as the in-place table did, including the explicit ^{:line :col} overwrite (lt_set's
;;     assoc) and a fresh begin replacing the state whole.
;;  2. concurrency — with recording begun ONCE on the main thread, 2 workers place 200 distinct
;;     forms each; every form's record must read back. A lost swap (a put that exits on a lost CAS,
;;     the D1-27 class) drops records and breaks the count.
;;     Run: vs mesh vs/test/vs/srcloc_atom_test.vs --workers 2
(ns srcloc-atom-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.reader :as rd]
            [vs.ir :as ir]))

(def src
  (str "(ns t)\n"                      ;; line 1
       "(defn f [x]\n"                 ;; line 2
       "  (+ x 1))\n"                  ;; line 3
       "(when (f 1)\n"                 ;; line 4
       "  (println [1 2]))\n"          ;; line 5
       "^{:line 40 :col 3} (f 2)\n"))  ;; line 6

(deftest recording-survives-the-atom-shape
  (rd/rt-loc-begin "t.vs")
  (let [fv (rd/read-string-all src nil)]
    (testing "the reader's records read back through the HAMT"
      (is (= [1 1 1 7 nil 1] (rd/rt-loc-of (nth fv 0))))
      (is (= [2 1 3 11 nil 1] (rd/rt-loc-of (nth fv 1))))
      (is (= [4 1 5 19 nil 1] (rd/rt-loc-of (nth fv 2)))))
    (testing "an explicit ^{:line :col} wins (the assoc overwrite)"
      (is (= [40 3 6 25 nil 1] (rd/rt-loc-of (nth fv 3)))))
    (testing "the compiled source's name is the one recording began with"
      (is (= "t.vs" (ir/vs-current-source-file))))
    (testing "clear swaps in an emptied state; the old records are gone"
      (ir/vs-clear-ir-source-positions)
      (is (nil? (rd/rt-loc-of (nth fv 0)))))
    (testing "a fresh begin replaces the state whole and recording continues"
      (rd/rt-loc-begin "u.vs")
      (is (= "u.vs" (ir/vs-current-source-file)))
      (let [fv2 (rd/read-string-all "(+ 1 2)" nil)]
        (is (= [1 1 1 8 nil 1] (rd/rt-loc-of (nth fv2 0))))))))

(deftest first-put-on-a-fresh-state
  ;; the B1 line (D6-25): the table atom is minted over a real empty HAMT root, so the FIRST
  ;; lt_put/lt_get on a brand-new state works. Before the fix the atom held 0 and the HAMT ops
  ;; read slab-header bytes as nodes — this readback came back wrong.
  (rd/rt-loc-begin "fresh.vs")
  (let [fv (rd/read-string-all "(+ 1 2)" nil)]
    (is (= [1 1 1 8 nil 1] (rd/rt-loc-of (nth fv 0))))))

(deftest concurrent-places-lose-nothing
  (rd/rt-loc-begin "conc.vs")
  (let [hits (atom 0)
        place (fn [base]
                (dotimes [i 200]
                  (let [fv (rd/read-string-all (str "(def w" base "x" i " " i ")") nil)]
                    (when (some? (rd/rt-loc-of (nth fv 0)))
                      (swap! hits inc)))))]
    (let [f1 (future (place 0))
          f2 (future (place 1))]
      (deref f1)
      (deref f2))
    (is (= 400 @hits))))
