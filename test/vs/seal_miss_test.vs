(ns seal-miss-test
  "THE SEAL MISS (kernel eve.vs seal_block / eve_block_image, 2026-12-08). A block another slab wrote can carry a DEFERRED
   slot (its SHA field 32 zero bytes, its image computed on demand) naming a page this slab has not faulted in. A path
   copy of that block (here: a dissoc under [:rooms :private :members]) copies the slot as it is and seals the copy.
   Before, the seal folded the 32 zero bytes for the slot whose child was not resident, so the copy's SHA was the digest
   of no content. Once the page was faulted in, every image of the copy hashed to something else: the broker refused
   the write's opening (claim/opening-hash, atom.broker e2e lane B3, remove-member). The seal must fold the child's
   image whether or not its page is resident.

   The fixture is a two-write history as a broker answers /deref: its pages and the root (aegis chat: genesis, then two
   add-members). The private room's node holds a deferred :messages slot into another of its pages, which no step below
   reads before the dissoc. The same dissoc is then run again after every page has been read (all resident), the common
   path, whose seal the fix leaves unchanged."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.net.pages :as tier]
            [vs.base.bin :as bin]
            [vs.merkle :as vm]))

(def fx (read-string (slurp "test/fixtures/seal-miss/deref.edn")))
(def P [:rooms :private :members])

;; the dissoc's root key with every page resident, on the pair before the fix (the common path's seal, pinned)
(def RESIDENT-KEY "63e60ecd1b44876bd9e65d0694d56d95d157dabf099ddf7becbd09085f8592b6")

(defn- bad-images
  "the [key sha] of every image in the opening op whose SHA-256 is not its key"
  [op]
  (vec (keep (fn [[k img]] (let [h (bin/hex (vs.core/rt-crypto-sha256 img))] (when (not= k h) [k h]))) op)))

(defn- opening [old new] (vm/opening old new (vm/diff-paths old new) {}))

(deftest a-copied-deferred-slot-seals-its-child-s-image
  (tier/install! (tier/store-tier (:pages fx)))
  (let [old (tier/root-value (:root fx))
        _ (is (= (:root-key fx) (vm/value-band old)) "the adopted root is the broker's")
        ;; THE MISS: nothing has read the private room's :messages page when the dissoc copies its node
        fresh (update-in old P dissoc "bob")
        fresh-key (vm/value-band fresh)
        fresh-op (opening old fresh)
        ;; THE COMMON PATH: every page read (resident), then the same dissoc
        _ (is (string? (pr-str old)))
        resident (update-in old P dissoc "bob")
        resident-key (vm/value-band resident)]
    (testing "the write itself"
      (is (= ["alice"] (vec (keys (get-in fresh P)))))
      (is (= fresh resident)))
    (testing "the seal over a slot whose page was not resident is the seal over the child's image"
      (is (= resident-key fresh-key) (str "fresh " fresh-key " resident " resident-key))
      (is (= [] (bad-images fresh-op)) "every image of the opening hashes to its key"))
    (testing "the common path: every child resident, the seal unchanged"
      (is (= RESIDENT-KEY resident-key) (str "resident " resident-key))
      (is (= [] (bad-images (opening old resident)))))))
