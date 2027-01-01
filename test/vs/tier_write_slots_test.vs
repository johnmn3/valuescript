;; vs-test-timeout: 1800 — MEASURED 2026-12-25 on a 4-core box shared with other jobs: compile 12.5 min (eve's reader and
;; its closure are in the program), run 4 min with values ten times these
(ns tier-write-slots-test
  "vs.base.net.pages/write-pages: A WRITTEN PAGE IS WHOLE — every slot in it that names a block carries that block's digest,
   and the digest is the hash of the block's own bytes. The reader here is eve's own (eve.net.pages/read-pages, the one
   every other host runs): it hashes every block it reaches and refuses a page when a block's digest is not the SHA its
   header or its parent's slot carries.

   Before (MEASURED 2026-12-25 on 5febf4addbf): the kernel seals a collection at its first crossing and does not write the
   digest back into the slots that name it (eve.vs THE PENDING COLLECTION SEAL, 2026-12-06), and write-pages copied the
   slots as they lay. A ValueScript reader filled the gaps in as it read; eve's refused both writes of
   test/vs/tier_write_prog.vs (pages: a block's digest is not the SHA its header carries), and
   test/vs/tier_write_xslab.py, which no gate runs, failed one row of 14."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [eve.net.bytes :as eb]
            [eve.net.pages :as ep]
            [vs.base.bin :as bytes]
            [vs.base.net.pages :as tier]
            [vs.crypto :as crypto]))

(def ^:private SIZES [1 3 80])   ;; one block, a few, many; at 1,000 the nested value and its reading fill the slab
(def ^:private ZERO-SHA (str/join (repeat 64 "0")))

;; ── the values, built when asked for (a literal is sealed before the program runs) ─────────────────────────────────
(defn- a-map [n] (into {} (map (fn [i] [(str "key-" i) (str "value number " i " of the map")])) (range n)))
(defn- a-vector [n] (mapv (fn [i] (str "item number " i " of the vector")) (range n)))
(defn- a-set [n] (into #{} (map (fn [i] (str "member number " i " of the set"))) (range n)))
(defn- nested [n]
  (reduce (fn [v i] (-> v
                        (update-in [:rooms :public :messages] conj {:id (str "m-" i) :ts (+ 1700000000000 i) :tags #{(str "tag-" i) :new}
                                                                    :text (str "message number " i " in the room")})
                        (assoc-in [:spent (str "nullifier-" i)] true)))
          {:rooms {:public {:messages []}} :spent {} :empty {:m {} :v [] :s #{}}}
          (range n)))

(defn- crossed "x, sealed now by a crossing of its own" [x] (tier/root-text x) x)
(defn- mixed
  "blocks that hold children sealed before them beside children that were not: a map, a vector and a set of the same kinds"
  [n]
  (let [kids (fn [f] (into [] (mapcat (fn [i] [(crossed (f (str "sealed-" i))) (f (str "fresh-" i))])) (range n)))
        a-kid (fn [t] {:id t :tags [t "tag"] :in {:side t}})]
    {:map (into {} (map (fn [k] [(:id k) k])) (kids a-kid)) :vector (kids a-kid) :set (set (kids a-kid))
     :sealed (crossed (a-map n)) :fresh (a-map n)}))

(defn- salt [label] (crypto/sha256 (str "tier-write-slots-test " label)))
(defn- write [label v held] (tier/write-pages v held (salt label)))

(def ^:private PIECE 400000)   ;; the chars slots-naming searches at a time: even, and far under BIG-TEXT-1's limit

(defn- slots-naming
  "[the slots of the pages texts that name a page of cids, how many of them carry no digest]. A slot is told by the page
   CID it holds (16 bytes, drawn from a hash: nothing else in a page repeats one), its digest 32 bytes on; the CID in a
   page's own header, byte 4, is not a slot. A text is searched in pieces of PIECE chars, each with the 127 chars after
   it, so a slot that begins in a piece is whole in it: str/index-of with a start copies the rest of the text at every
   call, and a page's text is over the size a compiled program gives back (docs/maintenance.md BIG-TEXT-1). MEASURED
   2026-12-29, pair a6564d81a53a08e6: the whole text searched, the program went from 224 MB to 2,034 MB in two seconds"
  [texts cids]
  (reduce (fn [acc [hex cid]]
            (loop [base 0 from 0 [n bare] acc]   ;; base: where the piece begins; from: where in the piece to search on
              (if (>= base (count hex))
                [n bare]
                (let [piece (subs hex base (min (count hex) (+ base PIECE 127)))
                      [on n bare] (loop [from from n n bare bare]
                                    (let [i (str/index-of piece cid from) at (when i (+ base i))]
                                      (cond (or (nil? i) (>= i PIECE)) [(max 0 (- from PIECE)) n bare]
                                            (or (= at 8) (odd? at)) (recur (inc i) n bare)
                                            :else (recur (+ i 32) (inc n)
                                                         (if (= ZERO-SHA (subs piece (+ i 64) (+ i 128))) (inc bare) bare)))))]
                  (recur (+ base PIECE) on [n bare])))))
          [0 0]
          (for [t texts :let [hex (bytes/hex (bytes/from-b64 t))] cid cids] [hex cid])))

(defn- read-by-eve "eve's reader over the written pages: its answer, or the reason it refused them" [root pages]
  (try (ep/read-pages (eb/from-b64 root) pages)
       (catch :default e {:refused (ex-message e)})))

(defn- check-written
  "the pages w (of the value v; pages: every page a reader needs, w's among them) are whole, by the scan and by eve"
  [label v w pages]
  (testing label
    (let [[slots bare] (slots-naming (vals (:pages w)) (keys pages))
          r (read-by-eve (:root w) pages)]
      (is (= 0 bare) (str bare " of the " slots " slots written carry no digest"))
      (is (nil? (:refused r)))
      (when-not (:refused r)
        (is (pos? (:checked r)) "eve hashed the blocks it reached")
        (is (= v (:value r)) "the value eve reads is the value written")))))

(deftest a-written-page-is-whole
  (doseq [[kind build] [["map" a-map] ["vector" a-vector] ["set" a-set] ["nested value" nested]
                        ["value of sealed and unsealed children" mixed]]
          n SIZES]
    (let [v (build n) label (str kind " of " n) w (write label v #{})]
      (check-written label v w (:pages w)))))

(deftest a-list-is-refused-by-name
  ;; the writer has never written a list (vs.merkle/block-pages' rule): a page with a list's slots in it does not exist
  (doseq [n SIZES v [(apply list (a-vector n)) {:under (apply list (a-vector n))}]]
    (is (thrown-with-msg? Exception #"a list is not written" (write "list" v #{})))))

(deftest a-write-over-adopted-pages-is-whole
  ;; a path copy of adopted blocks: its slots name pages the reader already holds, and those carry their digests too
  (doseq [n SIZES]
    (let [label (str "over " n)
          w0 (write (str label " first") (nested n) #{})
          _ (tier/install! (tier/store-tier (:pages w0)))
          v1 (-> (tier/root-value (:root w0))
                 (update-in [:rooms :public :messages] conj {:id "the new one" :text "one more message"})
                 (assoc-in [:spent "the new nullifier"] true))
          w1 (write (str label " second") v1 (set (keys (:pages w0))))
          pages (merge (:pages w0) (:pages w1))]
      (check-written label v1 w1 pages)
      (tier/install! (tier/store-tier pages))
      (is (= v1 (tier/root-value (:root w1))) "and a ValueScript reader reads the same value"))))

(deftest an-adopted-value-is-equal-as-it-was
  ;; the slot's seal-equality bits say where a digest does not decide =; a written slot must not claim more than it knows
  (let [adopt (fn [label v] (let [w (write label v #{})]
                              (tier/install! (tier/store-tier (:pages w)))
                              (assoc (tier/root-value (:root w)) :more 1)))   ;; a path copy: sealed over the written slots
        of (fn [x] {:a {:b [x "beside it"]}})
        nan (/ 0.0 0.0)]
    (is (= (assoc (of 0.0) :more 1) (adopt "zero" (of -0.0))) "0.0 = -0.0, their digests apart")
    (is (not= (assoc (of nan) :more 1) (adopt "nan" (of nan))) "NaN is not equal to itself, its digest is")
    (is (= (assoc {:a {:b (list 1 2 3)}} :more 1) (adopt "vector" {:a {:b (vec (range 1 4))}})) "a vector = the list of its items")
    (is (= (assoc (into (sorted-map) (of 5)) :more 1) (adopt "hash map" (of 5))) "a hash map = the sorted map of its entries")))
