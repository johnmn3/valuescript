(ns seal-pending-miss-test
  "THE SEAL MISS over PENDING blocks (kernel eve.vs coll_seal_pending, sstruct_seal_pending, _slot_image; 2026-12-25).
   Since the seal at the crossing (2026-12-09) a collection is built unsealed and its digest is made by whatever first
   asks for it. A value read from pages can carry a DEFERRED slot — it names a child and leaves its 32-byte image blank —
   and a path copy carries that slot along. When the child's page was not in memory as the digest was asked for, 32 zero
   bytes were hashed in the child's place and the result was stored as the block's digest. So one content had two
   digests; two contents that differ only under the missing page had ONE, and then answered for each other as map keys
   and set members.

   Now a seal that misses a child writes nothing: the row's page guard loads the page and the seal runs again, or the row
   throws and the block stays unsealed.

   Every value here is built twice: PLAIN, from literals, never near a page; and LATE, a change made to a value read
   back from pages whose other children are named by blank slots and whose pages nothing has asked for. Both have one
   digest."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.aegis.header :as h]
            [vs.base.bin :as bin]
            [vs.base.net.pages :as tier]
            [vs.base.net.walk :as walk]
            [vs.memstat :as m]))

;; ── the page store ───────────────────────────────────────────────────────────────────────────────────────────────
(def store (atom {}))      ; {cid page text}
(def gone (atom #{}))      ; the cids the store does not answer for
(def salts (atom 0))
(defn- salt "32 bytes no other write was given" [] (bin/join (repeat 8 (bin/u32le (swap! salts inc)))))

(defn- fresh!
  "no page in memory: every adopted region given back, the store installed again"
  []
  (tier/install! nil)
  (doseq [k (range (:regions (tier/stats)))] (vs.core/rt-region-release! (+ 65536 (* k tier/page-bytes))))
  (tier/install! (fn [cid] (when-not (contains? @gone cid) (get @store cid))))
  nil)

(defn- resident [] (count (filter (fn [cid] (contains? @store cid)) (tier/page-ids))))

(def ZEROS (apply str (repeat 64 "0")))
(def ZERO32 (bin/unhex ZEROS))
(defn- zeroed
  "the page's text with 32 zero bytes written `past` bytes after the start of each of the digests found in it"
  [text digests past]
  (let [b (bin/from-b64 text) h (bin/hex b)
        ats (sort (mapcat (fn [d] (loop [from 0 at []]
                                    (let [i (str/index-of h d from)]
                                      (cond (nil? i) at
                                            (odd? i) (recur (inc i) at)
                                            :else (recur (+ i 2) (conj at (+ past (quot i 2))))))))
                          digests))]
    (bin/to-b64
     (bin/join (loop [from 0 ats ats parts []]
                 (if (empty? ats)
                   (conj parts (bin/slice b from (count b)))
                   (recur (+ 32 (first ats)) (rest ats) (conj parts (bin/slice b from (first ats)) ZERO32))))))))

(defn- blank-slots
  "the page with every slot that names a page of cids left deferred: its 32-byte image zero"
  [text cids]
  (zeroed text cids 32))

(defn- write!
  "v's new blocks as pages in the store, every slot into an older page deferred: the root's text"
  [v]
  (let [old (set (keys @store))
        w (tier/write-pages v old (salt))]
    (swap! store merge (into {} (map (fn [[c t]] [c (blank-slots t old)]) (:pages w))))
    (:root w)))

(defn- history
  "x0, then each f of its result, every step read back from pages and written as pages of its own: the last root's text"
  [x0 & fs]
  (reduce (fn [root f] (fresh!) (write! (f (tier/root-value root)))) (write! x0) fs))

(defn- digest "the 32 bytes v's parent would carry for it, as hex (vs.merkle's value-band)" [v] (bin/hex-at (vs.core/rt-slot-bin v) 32 32))
(defn- node [s] {:x (str s "-" (count s))})

;; ── one content, one digest ──────────────────────────────────────────────────────────────────────────────────────
(defn- late-digest
  "[pages in memory when v was read, when (f v) was made, the digest of (f v), pages after]: v read from root with no other
   page in memory"
  [root f]
  (fresh!)
  (let [v0 (tier/root-value root) r (resident) v (f v0) r0 (resident) d (digest v)] [r r0 d (resident)]))
(defn- loaded-digest "the same with every page read first" [root f]
  (fresh!)
  (let [v0 (tier/root-value root)] (pr-str v0) (digest (f v0))))

(defn- one-digest
  "asserts that (f v), v read from root, has plain's digest whether or not v's other pages are in memory. by: who is to be the
   first to need the missing page, the digest or f itself (a value put into a set or used as a key is hashed there)"
  [what root f plain & [by]]
  (let [want (digest plain) [r r0 d r1] (late-digest root f)]
    (testing what
      (is (= want d) (str "pages in memory " r0 " -> " r1))
      (is (= want (loaded-digest root f)) "every page read first")
      (is (if (= by :f) (< r r0) (< r0 r1)) "there was a page to load: the case is the one meant"))))

;; delays: a compile through a session runs a program's top-level forms, so work done there would be done twice
(def MAP (delay (history {:b (node "b")} (fn [v] (assoc v :c (node "c"))) (fn [v] (assoc v :a (node "a"))))))
(def MAP2 (delay (history {:b (node "other")} (fn [v] (assoc v :c (node "c"))) (fn [v] (assoc v :a (node "a"))))))
(defn- late-of [root] (assoc (tier/root-value root) :a (node "new")))
(def PLAIN {:a (node "new") :b (node "b") :c (node "c")})
(def PLAIN2 {:a (node "new") :b (node "other") :c (node "c")})
(def TXT (delay (history {:b "a text"} (fn [v] (assoc v :c "one more")) (fn [v] (assoc v :a (node "a"))))))
(def TXT2 (delay (history {:b "another"} (fn [v] (assoc v :c "one more")) (fn [v] (assoc v :a (node "a"))))))
(defn- anew! "no page in memory, and none of the roots above still to be made: making one empties the memory again" []
  (run! force [MAP MAP2 TXT TXT2])
  (fresh!))
(def TEXTS {:a (node "new") :b "a text" :c "one more"})
(def TEXTS2 {:a (node "new") :b "another" :c "one more"})

(deftest a-map-over-two-missing-neighbours
  (one-digest "assoc" @MAP (fn [v] (assoc v :a (node "new"))) PLAIN)
  (one-digest "dissoc" @MAP (fn [v] (dissoc v :a)) {:b (node "b") :c (node "c")})
  (one-digest "over texts" @TXT (fn [v] (assoc v :a (node "new"))) TEXTS)
  (one-digest "one key more" @MAP (fn [v] (assoc v :d 4)) {:a (node "a") :b (node "b") :c (node "c") :d 4}))

(deftest a-value-that-holds-one
  (let [f (fn [v] (assoc v :a (node "new")))]
    (one-digest "in a vector" @MAP (fn [v] [(f v) 1]) [PLAIN 1])
    (one-digest "in a list" @MAP (fn [v] (list 0 (f v) 1)) (list 0 PLAIN 1))
    (one-digest "in the rest of a list" @MAP (fn [v] (rest (list 0 (f v) 1))) (list PLAIN 1))
    (one-digest "a list whose every node waits, each for the next" @MAP
                (fn [v] (list (f v) (assoc v :a 2) (assoc v :a 3) (assoc v :a 4)))
                (list PLAIN (assoc PLAIN :a 2) (assoc PLAIN :a 3) (assoc PLAIN :a 4)))
    (one-digest "the same, two nodes on" @MAP
                (fn [v] (next (next (list (f v) (assoc v :a 2) (assoc v :a 3) (assoc v :a 4)))))
                (list (assoc PLAIN :a 3) (assoc PLAIN :a 4)))
    (one-digest "in a set" @MAP (fn [v] #{(f v) 1}) #{PLAIN 1} :f)
    (one-digest "as a map key" @MAP (fn [v] {(f v) 1}) {PLAIN 1} :f)
    (one-digest "four deep" @MAP (fn [v] {:k [{:l (list 0 (f v))} 2]}) {:k [{:l (list 0 PLAIN)} 2]})
    (one-digest "beside a sibling that misses nothing" @MAP (fn [v] [{:s [1 2 3]} (f v) {:t [4 5]}])
                [{:s [1 2 3]} PLAIN {:t [4 5]}])))

(deftype Pair [a b])
(deftest a-fixed-layout-struct
  (let [f (fn [v] (assoc v :a (node "new")))]
    (one-digest "a struct" @MAP (fn [v] (Pair. (f v) 1)) (Pair. PLAIN 1))
    (one-digest "a struct in a vector" @MAP (fn [v] [(Pair. 0 (f v))]) [(Pair. 0 PLAIN)])))

(deftest a-vector
  (let [r (history [(node "b")] (fn [v] (conj v (node "c"))) (fn [v] (conj v (node "a"))))]
    (one-digest "assoc" r (fn [v] (assoc v 2 (node "new"))) [(node "b") (node "c") (node "new")])
    (one-digest "conj" r (fn [v] (conj v 7)) [(node "b") (node "c") (node "a") 7]))
  (let [ns40 (mapv (fn [i] (node (str "n" i))) (range 40))
        r (history ns40 (fn [v] (assoc v 35 (node "x"))))]
    (one-digest "assoc in a trie of two levels" r (fn [v] (assoc v 36 (node "new")))
                (assoc ns40 35 (node "x") 36 (node "new")))
    (one-digest "conj on it" r (fn [v] (conj v (node "new"))) (conj (assoc ns40 35 (node "x")) (node "new")))))

(deftest a-set
  (let [r (history #{(node "b")} (fn [v] (conj v (node "c"))) (fn [v] (conj v (node "a"))))]
    (one-digest "conj" r (fn [v] (conj v (node "new"))) #{(node "b") (node "c") (node "a") (node "new")})
    (one-digest "disj" r (fn [v] (disj v (node "a"))) #{(node "b") (node "c")})))

(deftest a-map-with-inner-nodes
  (let [m40 (into {} (map (fn [i] [i (node (str "n" i))]) (range 40)))
        r (history m40 (fn [v] (assoc v 35 (node "x"))))]
    (one-digest "assoc" r (fn [v] (assoc v 36 (node "new"))) (assoc m40 35 (node "x") 36 (node "new")))
    (one-digest "dissoc" r (fn [v] (dissoc v 1)) (dissoc (assoc m40 35 (node "x")) 1))))

(deftest a-second-seal-changes-nothing
  (anew!)
  (let [v (late-of @MAP) want (digest PLAIN) a (digest v) b (digest v)]
    (is (= [want want] [a b]))
    (is (= (digest (assoc PLAIN :z 1)) (digest (assoc v :z 1))) "a change made after the seal")))

;; ── two contents, two digests ────────────────────────────────────────────────────────────────────────────────────
(deftest two-values-apart-only-under-a-missing-page
  (testing "their digests, and hashes"
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2)]
      (is (= [(digest PLAIN) (digest PLAIN2)] [(digest v1) (digest v2)]))
      (is (= [(hash PLAIN) (hash PLAIN2)] [(hash v1) (hash v2)]))))
  (testing "hash asked first"
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2)] (is (= [(hash PLAIN) (hash PLAIN2)] [(hash v1) (hash v2)]))))
  (testing "="
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2)]
      (is (false? (= v1 v2)))
      (is (= PLAIN v1))
      (is (= v2 PLAIN2))))
  (testing "as map keys"
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2) kv {v1 :one}]
      (is (= :none (get kv v2 :none)) "a stranger finds nothing")
      (is (= :one (get kv v1 :none)))
      (is (= :one (get kv PLAIN :none)) "the plain value finds it")
      (is (= {PLAIN :one PLAIN2 :two} (assoc kv v2 :two)))
      (is (= 2 (count (assoc kv v2 :two))))))
  (testing "as set members"
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2) s #{v1}]
      (is (false? (contains? s v2)))
      (is (true? (contains? s PLAIN)))
      (is (= 2 (count (conj s v2))))
      (is (= #{PLAIN PLAIN2} (conj s v2)))))
  ;; the lookups above read both values before they make a key of them, and reading loads the page; and a key that holds a
  ;; collection of another page is made of a copy. A value over TEXTS is its own key: once `=` or `hash` had sealed it over
  ;; a missing page, it was looked up by that digest
  (testing "as keys and members, once something has asked for a digest"
    (doseq [[kind r1 r2 p1 p2] [["maps beneath" @MAP @MAP2 PLAIN PLAIN2] ["texts beneath" @TXT @TXT2 TEXTS TEXTS2]]
            [what ask] [["the digest" digest] ["hash" hash] ["= of another map" (fn [x] (= x {:a 1}))] ["= of an equal" (fn [x] (= x (assoc p1 :a (node "new"))))]]]
      (anew!)
      (let [v1 (late-of r1) v2 (late-of r2) many (into {} (map (fn [i] [[i] i])) (range 40))]
        (ask v1)
        (ask v2)
        (testing (str kind ", " what)
          (is (= :none (get {v1 :one} v2 :none)) "a stranger finds nothing")
          (is (= :none (get (assoc many v1 :one) v2 :none)) "nor in a large map")
          (is (false? (contains? #{v1} v2)))
          (is (= 2 (count (distinct [v1 v2]))))
          (is (= {p1 1 p2 1} (frequencies [v1 v2])))
          (is (= :one (get {p1 :one} v1 :none)) "the plain value's entry is found")
          (is (= :two (get (assoc many v2 :two) p2 :none)))
          (is (= [true false] [(= v1 p1) (= v1 v2)]))))))
  (testing "distinct, frequencies, group-by"
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2)]
      (is (= 2 (count (distinct [v1 v2 v1]))))
      (is (= {PLAIN 2 PLAIN2 1} (frequencies [v1 v2 v1])))
      (is (= 2 (count (group-by identity [v1 v2])))))))

;; ── writes: every retry loop ends, no update is lost ─────────────────────────────────────────────────────────────
(def holder nil)
(deftest writes-over-a-missing-page-end-and-lose-nothing
  (testing "an atom's value"
    (anew!)
    (let [v1 (late-of @MAP) v2 (late-of @MAP2) a (atom v1)]
      (is (= 1 (:z (swap! a assoc :z 1))))
      (is (= (assoc PLAIN :z 1) @a))
      (reset! a v1)
      (is (false? (compare-and-set! a v2 :lost)) "a stranger never wins")
      (is (= PLAIN @a))
      (is (true? (compare-and-set! a v1 v2)) "the value read wins")
      (is (= PLAIN2 @a))))
  (testing "an atom's metadata, and a var's"
    (anew!)
    (let [v1 (late-of @MAP) a (atom 0 :meta v1)]
      (is (= 1 (:z (alter-meta! a assoc :z 1))))
      (is (= 2 (:y (alter-meta! a assoc :y 2))))
      (is (= (assoc PLAIN :z 1 :y 2) (meta a)))
      (reset-meta! a (late-of @MAP2))
      (is (= PLAIN2 (meta a)))
      (alter-meta! (var holder) assoc :late (late-of @MAP))
      (alter-meta! (var holder) assoc :more 1)
      (is (= [PLAIN 1] ((juxt :late :more) (meta (var holder)))))))
  (testing "a var's root"
    (anew!)
    (alter-var-root (var holder) (constantly (late-of @MAP)))
    (alter-var-root (var holder) assoc :z 1)
    (is (= (assoc PLAIN :z 1) holder))
    (alter-var-root (var holder) (constantly nil)))
  (testing "a lazy seq's state, a delay's, a volatile's"
    (anew!)
    (let [v (late-of @MAP) s (lazy-seq (cons v (lazy-seq (list (late-of @MAP2))))) d (delay (late-of @MAP2)) w (volatile! v)]
      (is (= [PLAIN PLAIN2] (vec s)))
      (is (= [PLAIN PLAIN2] (vec s)))
      (is (= PLAIN2 @d))
      (vswap! w assoc :z 1)
      (is (= (assoc PLAIN :z 1) @w))))
  (testing "four threads swap one atom, each its own key"
    (anew!)
    (let [a (atom (late-of @MAP))]
      (dorun (map deref (mapv (fn [t] (future (dotimes [i 25] (swap! a assoc [t i] (late-of @MAP))))) (range 4))))
      (is (= 103 (count @a)))
      (is (every? (fn [t] (every? (fn [i] (= PLAIN (get @a [t i]))) (range 25))) (range 4))))))

(deftest threads-that-seal-one-value-agree
  (dotimes [round 5]
    (anew!)
    (let [v (late-of @MAP) l (rest (list 0 v 1))
          ds (mapv deref (mapv (fn [i] (future (if (even? i) [(digest v) (digest l)] (let [y (digest l)] [(digest v) y])))) (range 6)))]
      (is (= #{[(digest PLAIN) (digest (list PLAIN 1))]} (set ds)) (str "round " round)))))

;; ── what leaves the process ──────────────────────────────────────────────────────────────────────────────────────
(defn- sha [b] (bin/hex (vs.core/rt-crypto-sha256 b)))
(defn- child-image "the image a slot naming v would carry, made now, as hex" [v]
  (let [k (vs.core/rt-child-image (vs.core/rt-addr v)) img (bin/hex (vs.core/rt-block-text-bin (+ 32 (vs.core/rt-addr k)) 32))]
    (vs.core/rt-kstat-free k)
    img))
(deftest an-image-is-its-headers
  (testing "the block's image asked for first: its SHA-256 is the digest, here and never paged"
    (anew!)
    (let [v (late-of @MAP) img (vs.core/rt-block-image-bin (vs.core/rt-addr v))]
      (is (= (digest PLAIN) (sha img)))
      (is (= (digest PLAIN) (digest v)))))
  (testing "asked for after the digest"
    (anew!)
    (let [v (late-of @MAP) d (digest v)] (is (= [(digest PLAIN) d] [(sha (vs.core/rt-block-image-bin (vs.core/rt-addr v))) (digest PLAIN)]))))
  (testing "its child image"
    (anew!)
    (is (= (digest PLAIN) (child-image (late-of @MAP)))))
  (testing "the verifier"
    (anew!)
    (is (= 1 (h/seal-verify (late-of @MAP))) "an unsealed value is sealed, then checked")
    (anew!)
    (let [v (late-of @MAP)] (digest v) (is (= 1 (h/seal-verify v))))))

(deftest the-page-writer-names-the-true-digest
  (anew!)
  (let [v (late-of @MAP) w (tier/write-pages v (set (keys @store)) (salt))]
    (is (= (digest PLAIN) (bin/hex-at (bin/from-b64 (:root w)) 32 32)))
    (is (= 1 (count (filter (fn [t] (str/includes? (bin/hex (bin/from-b64 t)) (digest PLAIN))) (vals (:pages w)))))
        "the root's block carries it in its header"))
  ;; a slot that leaves blank makes every other reader of the page refuse the block, so the writer fills it, and needs the
  ;; neighbour for that: a page it does not hold it asks the tier for
  (testing "written over neighbours not in memory"
    (doseq [[what before] [["nothing asked of it" (fn [v] v)]
                           ["sealed, the neighbours' pages given back since" (fn [v] (digest v) (fresh!) v)]]]
      (testing what
        (anew!)
        (let [old (set (keys @store))
              w (tier/write-pages (before (late-of @MAP)) old (salt))
              named (for [t (vals (:pages w)) c old :when (str/includes? (bin/hex (bin/from-b64 t)) c)] [t c])]
          (is (= 2 (count named)) "the slots of :b and :c")
          (is (every? (fn [[t c]] (not= t (blank-slots t #{c}))) named) "each with its image")
          (swap! store merge (:pages w))
          (fresh!)
          (is (= PLAIN (tier/root-value (:root w)))))))))

(defn- walked "the key v walks to, or the refusal's words" [v]
  (try (let [w (walk/walk v)]
         (if (every? (fn [[k img]] (contains? #{(sha img) (walk/xor-ee (sha img))} k)) (apply dissoc (:blocks w) (keys (:bands w))))
           (:root w) [:an-image-not-its-key (:root w)]))
       (catch Throwable e (str "refused: " (.getMessage e)))))
(deftest the-wire-walk-answers-the-true-key-or-refuses
  ;; vs.base.net.walk cuts a value for a content-addressed store; a child it reaches only through a page of another
  ;; writer it may refuse, by name. What it may never do is answer a key that is not the content's
  (doseq [[what f want] [["first thing asked" (fn [v] v) PLAIN]
                         ["after its digest" (fn [v] (digest v) v) PLAIN]
                         ["nested, after its digest" (fn [v] (let [n {:k [v 1]}] (digest n) n)) {:k [PLAIN 1]}]]]
    (anew!)
    (let [r (walked (f (late-of @MAP)))]
      (println "walk," what "->" r)
      (is (or (= (digest want) r) (and (string? r) (str/starts-with? r "refused: "))) what))))

(deftest a-record-attested-over-a-missing-page
  (let [args {:epoch 7 :spec-id (bin/of-ints (repeat 32 1)) :evaluator (bin/of-ints (repeat 16 2))}
        plain (assoc PLAIN :r 1)]
    (is (= 0 (h/attest! plain args)))
    (anew!)
    (let [v (assoc (late-of @MAP) :r 1)]
      (is (= 0 (h/attest! v args)) "sealed, not refused as already attested")
      (is (= (digest plain) (digest v)))
      (is (= 1 (h/seal-verify v)))
      (is (= 7 (:epoch (h/header-ext v))))
      (is (= -1 (h/attest! v args)) "once"))))

;; ── a page no store answers for ──────────────────────────────────────────────────────────────────────────────────
(def FLUSH-MODE 960)      ; header-map.vs TALLY_FLUSH_MODE_OFF: 0 strict · 1 batched
(defn- live [] (reduce + (:live (m/classes))))
(defn- refused [f] (try (f) :answered (catch Throwable e (if (seq (str (.getMessage e))) :refused :no-message))))
(defn- growth
  "the live blocks n calls of f leave, and 4n more. Exact: the freed blocks are given back at once meanwhile (the tally's
   flush strict). Batched, the live count swings by a few thousand blocks whatever runs"
  [n f]
  (let [mode (wasm-memory-read-u32 0 FLUSH-MODE) run (fn [n] (dotimes [_ n] (refused f)))]
    (wasm-memory-write-u32 0 FLUSH-MODE 0)
    (try (run 20)
         (let [a (live) _ (run n) b (live) _ (run (* 4 n)) c (live)] [(- b a) (- c b)])
         (finally (wasm-memory-write-u32 0 FLUSH-MODE mode)))))
(deftest a-page-that-cannot-be-loaded
  (anew!)
  (let [root-page (bin/hex-at (bin/from-b64 @MAP) 0 16)
        others (set (remove (fn [c] (= c root-page)) (keys @store)))
        v (late-of @MAP) w (late-of @MAP2) kv {:some :map}
        rows {:digest (fn [] (digest v))
              :image (fn [] (vs.core/rt-block-image-bin (vs.core/rt-addr v)))
              :child-image (fn [] (child-image v))
              :nested (fn [] (digest [[1] {:k v}]))
              :key (fn [] (get kv v))
              :assoc (fn [] (assoc kv v 1))
              :member (fn [] (contains? #{1 2} v))
              :equal (fn [] (= v PLAIN))
              :hash (fn [] (hash v))
              :verify (fn [] (h/seal-verify v))
              :attest (fn [] (h/attest! v {:epoch 1 :spec-id (bin/of-ints (repeat 32 1)) :evaluator (bin/of-ints (repeat 16 2))}))
              :write (fn [] (tier/write-pages v (set (keys @store)) (salt)))}]
    (reset! gone others)
    (testing "every row that needs the digest says so"
      (is (= (into {} (map (fn [[k _]] [k :refused]) rows))
             (into {} (map (fn [[k f]] [k (refused f)]) rows)))))
    (testing "nothing is held at the throw"
      (let [lag (fn [] (swap! salts inc) (- (vs.core/rt-epoch-current) (vs.core/rt-epoch-min-safe)))
            p0 (lag)]
        (doseq [[k f] rows]
          (let [n (if (= k :write) 50 400) [a b] (growth n f)]
            (is (< b (quot n 5)) (str k " keeps " a " blocks over " n " calls, " b " over " (* 4 n) " more"))))
        (let [p1 (lag)] (is (<= p1 (+ p0 2)) (str "epochs the oldest reader lags by " p0 " -> " p1)))))
    (testing "the page back, the digest is the true one"
      (reset! gone #{})
      (is (= (digest PLAIN) (digest v)))
      (is (= {PLAIN 1} {v 1}))
      (is (= PLAIN2 w)))))

;; ── a page cut while its blocks were unsealed ────────────────────────────────────────────────────────────────────
(defn- header-sha "the digest in the header of v's block, read from the page `text` cut" [text v]
  (bin/hex-at (bin/from-b64 text) (+ 32 (mod (- (vs.core/rt-addr v) 65536) tier/page-bytes)) 32))
(defn- page-of [v] (vs.core/rt-page-cid-at (quot (- (vs.core/rt-addr v) 65536) tier/page-bytes)))

(deftest save-seals-before-it-cuts
  (let [v (assoc {:a (node "s1")} :b (node "s2")) kid (assoc (node "s3") :k (vec (range 3)))
        v (assoc v :kid kid)
        mine {(page-of v) v (page-of kid) kid} cut (atom {})
        st {:put (fn [cid text] (when (contains? mine cid) (swap! cut assoc cid text))) :get (fn [cid] nil)}]
    (tier/save! st v)
    (is (= (digest v) (header-sha (get @cut (page-of v)) v)) "the root's header in its page")
    (is (= (digest kid) (header-sha (get @cut (page-of kid)) kid)) "its child's")))

(deftest a-page-saved-with-a-blank-header-reads-true
  ;; a store written between 2026-12-09 and this change can hold such a page: b's header, and every slot that names b,
  ;; are blank. The page is not written to: the digest is made from the content, for the reader
  (let [r (history {:b (node "b")} (fn [v] (assoc v :c (node "c"))) (fn [v] (assoc v :a (node "a"))))
        b (digest (node "b")) keep @store
        blank (fn [text] (zeroed text [b] 0))]
    (swap! store (fn [s] (into {} (map (fn [[c t]] [c (blank t)]) s))))
    (one-digest "a parent of it" r (fn [v] (assoc v :a (node "new"))) PLAIN)
    (anew!)
    (let [kid (:b (tier/root-value r))]
      (is (= b (digest kid)) "itself")
      (is (= (node "b") kid))
      (is (= :hit (get {kid :hit} (node "b")) (get {(node "b") :hit} kid)) "as a key"))
    (reset! store keep)))
