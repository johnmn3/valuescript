(ns toolchain-wasm-test
  "vs.toolchain.wasm, the toolchain's wasm binary reader, with vs.toolchain.callgraph and vs.toolchain.facts
   (vs/toolchain/README.md), pinned on two fixtures of its corpus: tiny.wasm (hand-built from tiny.wat: every reader
   path, both trampoline layouts) and valuescript-core.wasm (the committed core). Each module's facts must equal its expected facts (fixtures/<fixture>.facts) byte for byte. The
   fixtures are read relative to the working directory: the suite runs from the repository root
   (vs/.vs-test-receipt.json), and from vs/ too."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.callgraph :as graph]
            [vs.toolchain.facts :as facts]))

(defn- fixture [f]
  (try (slurp (str "vs/toolchain/fixtures/" f))
       (catch Exception e (slurp (str "toolchain/fixtures/" f)))))

(defn- fixture-bin
  "the fixture's bytes as a binary (the core's value, slurp-bytes): the reader takes it through one view"
  [f]
  (try (slurp-bytes (str "vs/toolchain/fixtures/" f))
       (catch Exception e (slurp-bytes (str "toolchain/fixtures/" f)))))

(defn- refusal [bytes]
  (try (wasm/parse bytes) nil (catch Exception e (ex-message e))))

(deftest leb128
  (testing "the encoders"
    (is (= [0] (wasm/enc-u 0)))
    (is (= [0xe5 0x8e 0x26] (wasm/enc-u 624485)))
    (is (= [0x80 0x80 0x80 0x80 0x08] (wasm/enc-u 2147483648)))
    (is (= [0x7f] (wasm/enc-s -1)))
    (is (= [0x3f] (wasm/enc-s 63)))
    (is (= [0xc0 0x00] (wasm/enc-s 64)))
    (is (= [0x40] (wasm/enc-s -64)))
    (is (= [0xbf 0x7f] (wasm/enc-s -65)))
    (is (= [0xc0 0xbb 0x78] (wasm/enc-s -123456))))
  (testing "the decoders, on the tiny module's code section header (its size, 786, in two bytes at 312)"
    (let [s (fixture "tiny.wasm")]
      (is (= 786 (wasm/uleb s 312)))
      (is (= 314 (wasm/leb-end s 312)))
      (is (= 10 (wasm/sleb s 311))))))

(deftest tiny-module
  (let [s (fixture "tiny.wasm") m (wasm/parse s)]
    (testing "sections and the custom sections by name (the last of a name wins)"
      (is (= 16 (count (:sections m))))
      (is (= [1167 1173 14] (get (:customs m) "note")))
      (is (= 2 (:start m)))
      (is (= [4 5 6 5 3 6 4 9 5] (:elem-funcs m)))
      (is (= [4] (:global-funcs m))))
    (testing "imports of every kind; functions"
      (is (= [0 0 1 2 3 3 4] (mapv :kind (:imports m))))
      (is (= {:flags 3 :min 1 :max 4} (select-keys (nth (:imports m) 3) [:flags :min :max])))
      (is (= 2 (:nimp m)))
      (is (= 13 (:ndef m)))
      (is (= 2 (wasm/nparams m 11)))
      (is (= [817 819 951] (wasm/body m 11)))
      (is (= 820 (wasm/code-start m 11)))
      (is (= "_start" (wasm/export-name m 6)))
      (is (= {4 ["a" "a-again"] 14 ["_start"]} (wasm/func-exports m))))
    (testing "the name and vs-calls sections"
      (is (= "CALL/utility.call-by-name-1" (aget (wasm/func-names m) 12)))
      (is (= [[0 2 "a/b" 5 1139 1146] [1 0 "c/dispatch" 12 1146 1160]] (wasm/vs-calls m))))
    (testing "the walk: calls, return_calls, ref.funcs; a SIMD body is refused, never guessed"
      (is (= [[[0x12 4]] true] (wasm/walk m 5)))
      (is (= [[0xd2 4] [0x10 4] [0xd2 4]] (first (wasm/walk m 10))))
      (is (= false (second (wasm/walk m 9))))
      (is (= {:funcs [4 4 4] :globals [1 0 1] :indirect? true :ok? true} (wasm/refs m 10))))
    (testing "the immediates a rewrite patches, with their byte ranges (the offsets wasm-objdump prints)"
      (let [sites (fn [f] (wasm/reduce-sites m f (fn [acc k a] (conj acc [k a (wasm/leb-end s a) (wasm/site-value m k a)]))
                                             []))]
        (is (= [[:i32 318 319 6] [:global 320 321 2]] (sites 2)))
        (is (= [[:i32 349 350 0] [:type 351 352 0] [:table 352 353 1]] (sites 6)))
        (is (= [[:blocktype 441 442 3] [:blocktype 752 753 5]] (filterv (fn [x] (= :blocktype (first x))) (sites 10))))
        (is (nil? (sites 9)) "a body the walk cannot finish has no sites")))
    (testing "the trampolines: the linear arms, the content buckets, the shadowing rule"
      (let [t (graph/trampoline m 11) [live sh] (graph/live-arms (first (:groups t)))]
        (is (= :linear (:layout t)))
        (is (= 9 (count (first (:groups t)))))
        (is (= [6 3] [(count live) sh]))
        (is (= {:operand [:const -5] :kind :ret :target 4 :calls [[0x10 7] [0x10 4]]} (nth (first (:groups t)) 8))))
      (let [t (graph/trampoline m 12)]
        (is (= :bucketed (:layout t)))
        (is (= [3 2] (mapv count (:groups t))))
        (is (= [[0x10 1]] (:pre t))))
      (is (= :linear (:layout (graph/trampoline m 13))))
      (is (= 0 (count (first (:groups (graph/trampoline m 13)))))))
    (testing "the call graph discounts the shadowed arms; the reachable set follows"
      (let [g (graph/call-graph m nil) par (graph/reach g (graph/roots m))]
        (is (= [4 3 1] [(:shadowed g) (:tramps g) (:bucketed g)]))
        (is (= [9] (:bad g)))
        (is (= [[0x10 4] [0x10 5] [0x10 6] [0x10 7] [0x10 4] [0x10 0]] (graph/out-edges g 11)))
        (is (= [0 1 2 3 4 5 6 7 9 10 11 12 13 14] (graph/reached par)))
        (is (= -2 (aget par 8)))
        (is (= [-1 14] [(aget par 14) (aget par 11)]) "_start is a root; its first callee's parent is _start")
        (is (= 12 (aget par 1)) "the bucketed trampoline's prologue calls $hash"))
      (let [g (graph/call-graph m #{11 13})]
        (is (= 15 (count (graph/reached (graph/reach g (graph/roots m))))) "12 read whole: its shadowed arm reaches 8")))
    (testing "the roots; with a table, `_start`, the rows and the slots instead of the exports"
      (is (= [4 14 2 5 6 3 9] (mapv first (graph/roots m))))
      (is (= [14 7 12 2 4 5 6 3 9]
             (mapv first (graph/roots m {:rows [{:fi 7 :kind "member" :key "k"} {:fi -1 :kind "member" :key "gone"}]
                                        :slots [["link.init" 12] ["rest.new" -1]]})))))
    (testing "every fact, byte for byte"
      (is (= (fixture "tiny.facts") (facts/facts m nil)))
      (is (= (fixture "tiny.tramps.facts") (facts/facts m #{11 13}))))
    (testing "the module as a binary reads as its byte string does: parse and parse-code take one view"
      (let [b (fixture-bin "tiny.wasm") mb (wasm/parse b) cb (wasm/parse-code b) cs (wasm/parse-code s)]
        (is (binary? b))
        (is (= s (:bytes mb)))
        (is (= (fixture "tiny.facts") (facts/facts mb nil)))
        (is (= [(:sections cs) (:customs cs) (:nimp cs) (:ndef cs) (vec (:bodies cs))]
               [(:sections cb) (:customs cb) (:nimp cb) (:ndef cb) (vec (:bodies cb))]))
        (is (= "not a wasm module" (refusal (binary))))))))

(deftest refusals
  (let [s (fixture "tiny.wasm")]
    (is (= "not a wasm module" (refusal "")))
    (is (= "not a wasm module" (refusal (str "\u0002asm" (subs s 4)))) "a wrong magic byte")
    (is (= "section sizes overrun the module" (refusal (str (subs s 0 8) "\u0001"))) "cut after a section's id")
    (is (= "not a wasm module" (refusal (str (subs s 0 4) "\u0002" (subs s 5)))))
    (is (= "section sizes overrun the module" (refusal (subs s 0 100))))
    (is (= "section sizes overrun the module" (refusal (subs s 0 (- (count s) 1)))))))

(deftest real-artifact
  (testing "the committed core: every fact, byte for byte"
    (is (= (fixture "valuescript-core.facts") (facts/facts (wasm/parse (fixture "valuescript-core.wasm")) nil))))
  (testing "the committed core as a binary: the same facts"
    (is (= (fixture "valuescript-core.facts") (facts/facts (wasm/parse (fixture-bin "valuescript-core.wasm")) nil)))))
