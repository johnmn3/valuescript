(ns gen-net-fixtures
  "The G1 fixture corpus writer (eve's doc/network-atoms/IMPL-PLAN.md §2.3, §9 A1/A9): the blobs the VSv2 kernel's blocks
   travel as (WIRE.md §7) for a corpus of values, cut out of this program's own slab by vs.net.walk — the walker a
   network atom's swap! uploads through, so the corpus and the client are one reading — and written as EDN on stdout,
   one row per process:

     vs/scripts/gen-net-fixtures            (the driver: one `vs run` per row, the row named in ./.gen-row)

   One row per value: {:name :value (pr-str) :root (its key, 64 hex) :set-root? :portable? :blocks [{:sha (the key) :kind
   :image (hex: a collection block's wire image — the bytes its SHA @80 is the SHA-256 of — or a value blob's
   canonical bytes)} …] :keys [{:key hex :hash hex} …] (every map / set node's inline entries: the stored key bytes and
   the 16-B xxh3_128 the node holds for them — the G2 vectors on real keys) :leaves [{:cid hex :bytes hex :band hex} …]
   (every value blob: its 16-B head, its bytes, its key — the SHA-256 of its canonical bytes)}. A value the walker
   refuses (vs.net.walk's NOT PORTABLE) is a row {:name :value :portable? false :error msg} with no blocks.

   Every blob is CHECKED by the walker as it is cut: a collection block's image hashes to its SHA @80 (the kernel's
   seal), each parent's band is its child's key, a value blob's canonical bytes hash to its band. A USER namespace on purpose (no marker): the corpus is what a user
   program writes — Clojure's model, whose doubles and longs are the boxed kinds the kernel images as UPA2dbl / UPA2lng —
   and the consumers read each row's printed value in that model."
  (:require [vs.base.bin :as bytes]   ; walk-all's images are binaries (vs.base.net.walk, U1b)
            [vs.net.blobs :as walk]))

(def -where (atom nil))

(defn- hex-chunks
  "the hex text of s printed in pieces (a string past ~8 K characters is a rope pr-str trips on, IMPL-PLAN.md §9 A2)"
  [s]
  (let [n (bytes/len s)]
    (doseq [i (range 0 n 2048)] (print (bytes/hex-at s i (- (min n (+ i 2048)) i))))))

(defn- key-pairs
  "the G2 vectors of a hamt node's wire image: each inline key's stored bytes with the 16-B hash the node holds for it
   (ExtCID v3: the image carries a 64-B slot as the 32-byte image it holds @32 — eve.vs THE SEAL IMAGE, vs.net.walk's
   slot-positions — and a 64-B kv value that is a slot as those 32)"
  [image]
  (let [tag (bytes/at image 0)]
    (cond
      (= tag 0x01)
      (let [cc (walk/popcount* (bytes/read-u32le image 9)) dc (walk/popcount* (bytes/read-u32le image 5))
            h0 (+ 13 (* cc 32))]
        (loop [i 0 kv (+ h0 (* dc 16)) acc []]
          (if (>= i dc)
            acc
            (let [klen (bytes/read-u32le image kv) vlen (bytes/read-u32le image (+ kv 4 klen))]
              (recur (inc i) (+ kv 8 klen (if (and (= vlen 64) (< (+ cc i) 32)) 32 vlen))
                     (conj acc {:key (bytes/hex-at image (+ kv 4) klen)
                                :hash (bytes/hex-at image (+ h0 (* i 16)) 16)}))))))
      (= tag 0x03)
      (let [n (bytes/at image 1) h (bytes/hex-at image 5 16)]
        (loop [i 0 kv 37 acc []]
          (if (>= i n)
            acc
            (let [klen (bytes/read-u32le image kv) vlen (bytes/read-u32le image (+ kv 4 klen))]
              (recur (inc i) (+ kv 8 klen (if (and (= vlen 64) (< i 32)) 32 vlen))
                     (conj acc {:key (bytes/hex-at image (+ kv 4) klen) :hash h}))))))
      :else [])))

(defn gen-row [name value]
  (let [w (walk/walk-all value (fn [_] false))
        ks (sort (keys (:blocks w)))
        kinds (:kinds w)]
    {:name name :value (pr-str value) :root (:root w) :set-root? (:set-root? w) :portable? true
     :blocks (mapv (fn [k] {:sha k :kind (get kinds k) :image (get (:blocks w) k)}) ks)
     :keys (vec (mapcat (fn [k] (when (contains? #{:hamt-node :collision-node} (get kinds k)) (key-pairs (get (:blocks w) k)))) ks))
     :leaves (vec (keep (fn [k] (when (= :value (get kinds k))
                                  (let [img (get (:blocks w) k)]
                                    {:cid (bytes/hex-at img 0 16) :bytes (bytes/hex-at img 24 (- (bytes/len img) 24))
                                     :band k})))
                        ks))}))

(defn- print-row!
  "the row as EDN, one block a line"
  [row]
  (println (str "{:name " (pr-str (:name row)) " :value " (pr-str (:value row)) " :root " (pr-str (:root row))
                " :set-root? " (:set-root? row) " :portable? " (:portable? row) " :blocks ["))
  (doseq [b (:blocks row)]
    (print (str "{:sha " (pr-str (:sha b)) " :kind " (pr-str (:kind b)) " :image \""))
    (hex-chunks (:image b))
    (println "\"}"))
  (println (str "] :keys " (pr-str (:keys row)) " :leaves " (pr-str (:leaves row)) "}")))

(defn- print-refusal! [name value e]
  (println (str "{:name " (pr-str name) " :value " (pr-str (pr-str value)) " :portable? false :error "
                (pr-str (ex-message e)) " :blocks [] :keys [] :leaves []}")))

;; ── the corpus ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- s-of [n] (apply str (map (fn [i] (subs "abcdefghijklmnopqrstuvwxyz0123456789" (mod i 36) (inc (mod i 36)))) (range n))))
(defn- rs
  "a string equal to s, built at run time (a literal is an interned constant in a region the generator cannot read)"
  [s]
  (apply str (map (fn [i] (subs s i (inc i))) (range (count s)))))

;; every value a top-level def, built BEFORE the corpus vector (a value built inside a vector literal is sealed under the
;; literal's own construction)
(def c-empty-map {})
(def c-one-entry {:a 1})
(def c-three-entries {:a 1 :b 2 :c 3})
(def c-str-keys-40 (zipmap (map (fn [i] (str "k" i)) (range 40)) (range 40)))
(def c-str-keys-300 (zipmap (map (fn [i] (str "key-" i)) (range 300)) (range 300)))
(def c-int-keys {0 :zero 1 :one -1 :minus 2147483647 :max})
(def c-string-values {:a (rs "x") :b (rs "") :c (rs "0123456789abcdef") :d (s-of 128) :e (s-of 240) :f (s-of 241) :g (s-of 300) :h (s-of 4000)})
(def c-empty-vec [])
(def c-vec-3 [1 2 3])
(def c-vec-40 (vec (range 40)))
(def c-vec-1100 (vec (range 1100)))
(def c-vec-of-strings [(rs "") (rs "abc") (rs "12345678") (rs "0123456789abcdef") (s-of 128) (s-of 240) (s-of 241) (s-of 300)])
(def c-vec-of-kinds [nil true false 0 -1 2147483647 -2147483648 :kw 'sym \c])
(def c-vec-of-doubles [2.5 0.5 -1.25])   ;; no whole double: the language model prints -1.0 as -1, which a reader takes for an int
(def c-empty-list '())
(def c-list-3 '(1 2 3))
(def c-list-mixed (list 1 (rs "two") [3] :k))
(def c-empty-set #{})
(def c-set-3 #{1 2 3})
(def c-set-40 (set (range 40)))
(def c-set-of-strings #{(rs "a") (rs "bb") (rs "ccc")})
(def c-nested {:v [1 {:m #{2}}] :l (list 1) :s (rs "str") :n {:deep {:er [1 [2 [3]]]}}})

(def corpus
  [["empty-map" c-empty-map]
   ["one-entry" c-one-entry]
   ["three-entries" c-three-entries]
   ["str-keys-40" c-str-keys-40]
   ["str-keys-300" c-str-keys-300]
   ["int-keys" c-int-keys]
   ["string-values" c-string-values]
   ["empty-vec" c-empty-vec]
   ["vec-3" c-vec-3]
   ["vec-40" c-vec-40]
   ["vec-1100" c-vec-1100]
   ["vec-of-strings" c-vec-of-strings]
   ["vec-of-kinds" c-vec-of-kinds]
   ["vec-of-doubles" c-vec-of-doubles]
   ["empty-list" c-empty-list]
   ["list-3" c-list-3]
   ["list-mixed" c-list-mixed]
   ["empty-set" c-empty-set]
   ["set-3" c-set-3]
   ["set-40" c-set-40]
   ["set-of-strings" c-set-of-strings]
   ["nested" c-nested]])

(def -only                            ; the row to emit alone, named in the file .gen-row of the working directory
  (try (let [r (clojure.string/trim (slurp ".gen-row"))] (if (= "" r) nil r)) (catch :default _ nil)))
                                      ; (`vs run` forwards no environment; one process per row bounds the slab: a
                                      ; compiled program frees only what an atom's write replaces)

(when (nil? -only) (println "["))
(doseq [[name value] corpus
        :when (or (nil? -only) (= -only name))]
  (binding [*out* *err*] (println "row" name "mem-pages" (vs.core/rt-memory-pages)))
  (let [row (try (gen-row name value)
                 (catch :default e
                   (if (re-find #"not portable" (or (ex-message e) ""))
                     (do (print-refusal! name value e) nil)
                     (do (binding [*out* *err*] (println "ROW FAILED" name ":" (ex-message e) (pr-str (ex-data e)))) nil))))]
    (when row (print-row! row))))
(when (nil? -only) (println "]"))
