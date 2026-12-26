(ns toolchain-bake-test
  "vs.toolchain.bake, the cut baker (vs/toolchain/README.md), pinned piece by piece: its LEB128 writer, the manifests'
   JSON writer (vs.toolchain.manifest's since it left bake.vs), its binding digest, its literal-def reader, its index
   sort, its alias spans and its view of a module through the reader (vs.toolchain.wasm). The whole bake's gate is vs/toolchain/bake-cut's: the cut, its names, its sealed table and its
   manifest byte-identical to the JS bake's. The inputs are read relative to the working directory: the suite runs
   from the repository root (vs/.vs-test-receipt.json), and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bake :as bake]
            [vs.toolchain.manifest :as manifest]
            [vs.file :as file]))

(defn- input [f]
  (try (file/read-file (str "vs/src/vs/kernel/wasm/" f))
       (catch Exception e (file/read-file (str "src/vs/kernel/wasm/" f)))))

(bake/init-bytes!)

(defn- bytes-of [s] (mapv (fn [i] (.charCodeAt s i)) (range (.-length s))))   ;; the bytes of s

(deftest leb128
  (is (= [229 142 38] (bytes-of (bake/uleb 624485))))
  (is (= [255 255 255 127] (bytes-of (bake/uleb 268435455))))
  (is (= [192 187 120] (bytes-of (bake/sleb -123456))))
  (is (= [0] (bytes-of (bake/sleb 0))))
  (is (= [127] (bytes-of (bake/sleb -1))))
  (is (= [128 1] (bytes-of (bake/sleb 128)))))

(deftest json
  (testing "JSON.stringify(v, null, 2)'s layout: keys in order, two spaces a level, {} and [] when empty"
    (is (= "{\n  \"a\": 1,\n  \"b\": [\n    true,\n    null\n  ],\n  \"c\": {}\n}"
           (manifest/json-text [:object "a" 1 "b" [true nil] "c" [:object]] ""))))
  (is (= "\"q\\\"\\\\\\n\"" (manifest/json-text "q\"\\\n" ""))))

(deftest binding-digest
  (testing "FNV-1a-64 of \"abc\" is 0xe71fa2190541574b, as [lo hi]; parts hash as one stream"
    (is (= [88168267 3877610009] (bake/fnv64 ["abc"])))
    (is (= [88168267 3877610009] (bake/fnv64 ["a" "bc"])))))

(deftest literal-defs
  (testing "a line-leading (def NAME <int>) or (def NAME (atom <int>)), plain ones first; a negative hex is 0"
    (is (= [["a.b/x" 12 false] ["a.b/h" 31 false] ["a.b/n" -7 false] ["a.b/nh" 0 false] ["a.b/at" 5 true]]
           (vec (bake/def-literal-forms (str "(ns a.b)\n(def x 12)\n(def h 0x1F )\n(def m (foo))\n(def at (atom 5))\n"
                                             "(def n -7)\n  (def indented 1)\n(def nh -0x10)\n")))))))

(deftest index-sort
  (let [order (fn [v] (let [o (bake/sort-indices (fn [i j] (< (nth v i) (nth v j))) (count v))] (mapv (fn [k] (aget o k)) (range (count v)))))]
    (is (= [2 0 3 1] (order [30 50 10 40])))
    (testing "stable: equal keys keep their order"
      (is (= [1 3 0 2] (order [2 1 2 1]))))))

(deftest alias-spans
  (is (= [[8 4]] (bake/alias-spans "vs.core/conj")))
  (is (= [[8 7] [11 4]] (bake/alias-spans "vs.core/vs-conj")))
  (testing "past -c2-, the tail with its trailing digits cut one by one"
    (is (= [[8 8] [12 4] [12 3]] (bake/alias-spans "vs.core/-c2-nth2")))))

(defn- section [id payload] (bake/join-bytes [(bake/byte-str id) (bake/uleb (.-length payload)) payload]))
(defn- named [s] (bake/join-bytes [(bake/uleb (.-length s)) s]))
;; (The closure census and its RESULT-ABI dispositions had a module and a deftest here. Their code left bake.vs with the
;; removals its `plan` names — "D9-18: the census is deleted — it decided no byte" — and this file, whose runs stopped
;; before they got here, still called it: callee-table, cid-census, cid-prefix, disposition, result-abi-dispositions.)

(defn- leb
  "the unsigned LEB128 at i of a byte string: [value next-index]"
  [s i]
  (loop [i i shift 1 v 0]
    (let [c (.charCodeAt s i) v (+ v (* shift (bit-and c 127)))]
      (if (< c 128) [v (inc i)] (recur (inc i) (* shift 128) v)))))

(defn- section-count
  "the entry count a module's section `id` opens with, read from its bytes by this file alone; 0 with no such section"
  [s id]
  (loop [i 8]
    (if (>= i (.-length s))
      0
      (let [[size at] (leb s (inc i))]
        (if (= id (.charCodeAt s i)) (nth (leb s at) 0) (recur (+ at size)))))))

(deftest module-view
  (let [bytes (input "kernel.wasm")
        kn (bake/read-module "kernel" bytes true)]
    ;; the TREE's kernel.wasm (`input`): what the reader answers against the counts its sections open with, which this
    ;; file reads itself. (The two counts were written here as numbers, 1,796 bodies and 959 exports last, and went out of
    ;; date with every kernel landing: 1,910 and 995 on 2026-12-25, counted outside ValueScript.) Since the native-call
    ;; dispatch table (7bc51fc801) the kernel carries a table and an elem section, which the bake reads with `tables?` true
    ;; (bake.vs read-module's kernel row): this read is the bake's own.
    (testing "kernel.wasm through the reader: every body and every export its sections count, no function import"
      (is (= 0 (bake/n-imports kn)))
      (is (< 1000 (section-count bytes 10)) "the kernel's own code section, not an empty file")
      (is (= (section-count bytes 10) (bake/n-bodies kn)))
      (is (= (section-count bytes 7) (count (:exports kn))))
      (is (= ["size_to_class" 1] (first (bake/func-exports kn)))))
    (testing "a rewrite that changes nothing gives the body's bytes back"
      (is (every? (fn [d] (= (bake/body kn d) (bake/rewrite-body kn d (fn [kind v] nil)))) (range 20)))))
  (testing "an import that is neither a function nor the memory (here a global) is refused, as the JS bake refuses it"
    (is (= "bake: g: import kind 3 unsupported here"
           (try (bake/read-module "g" (bake/join-bytes [(bake/bytes-of-ints [0 97 115 109 1 0 0 0])
                                                        (section 2 (bake/join-bytes [(bake/uleb 1) (named "env") (named "g")
                                                                                     (bake/bytes-of-ints [3 127 0])]))])
                                  false)
                nil
                (catch Exception e (ex-message e)))))))
