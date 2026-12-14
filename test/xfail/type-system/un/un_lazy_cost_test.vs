(ns un-lazy-cost-test
  "THE LAZY DEF ROOT's fifth condition (type-system unit N, L2; the coordinator, 2026-12-14 11:38 AM ET: \"a def that
   claims a cost (cost-wants-cert?) stays eager, beside rule A's four\"). A def root of THE SESSION whose metadata is
   constant data takes no second statement: its metadata rides the def node as one printed text and its own module
   answers it from `$meta` (analyzer.vs vs-def-core, rule A).
   A def that claims a cost (unit 7 §2.2: `cost-wants-cert?`, a claim key on the name, in the def's metadata or on the
   namespace) keeps the eager statement, because its certificate is computed from the def node and merged into that
   statement's metadata (`cost-meta-with-cert`).
   The two shapes are read from the analyzer run in this process, at its own layer (vs-analyze answers AST nodes, the
   0x41 family; the IR is made later): the lazy root is one def node (type key 0x41444546, \"ADEF\"), the eager one a do
   node (0x41444f20, \"ADO \") of the def and its metadata statement. MEASURED on L1's pair #4 8853641af46c411c
   (2026-12-14, 6:52 PM ET): vs-analyze answers 0x41444f20 for an eager `defn` and `def` in a named namespace. Each
   def is analyzed as THE SESSION's standing form is: the root mark set to its name (ses-root-def, as ses-top-unroll
   sets it), in a named namespace (user-def-meta? is false in none). The namespace's own claim is not pinned here: a
   namespace context made in a test carries no metadata.
   Red until L2's pair lands; it moves to test/vs then."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.jit-wasm :as jw]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]))

(defn- analyzed-root
  "the node the analyzer answers for the first form of `src`, analyzed as a standing def root of THE SESSION in the
   namespace `nsn`"
  [src nsn]
  (let [form (jw/ir-nth (an/form-vec (rd/read-string-all src nil)) 0)]
    (reset! an/ses-root-def (an/ses-root-def-name form))
    (an/vs-analyze form (sc/sc-new) (sc/nsc-new nsn) nil)))

(defn- shape [node]
  (let [k (jw/ir-type-key node)]
    (cond (= k 0x41444546) :lazy
          (= k 0x41444f20) :eager
          :else k)))

(deftest a-def-without-a-claim-goes-lazy
  (is (= :lazy (shape (analyzed-root "(defn f [x] x)" "un.lazy-a"))) "one def node, its metadata on it")
  (is (= :lazy (shape (analyzed-root "(def k 1)" "un.lazy-b"))) "a value def the same"))

(deftest the-same-def-claiming-a-cost-stays-eager
  (testing "the claim on the name"
    (is (= :eager (shape (analyzed-root "(defn ^:no-alloc f [x] x)" "un.lazy-c")))))
  (testing "the claim in the def's attribute map"
    (is (= :eager (shape (analyzed-root "(defn f {:no-alloc true} [x] x)" "un.lazy-d")))))
  (testing "a pin: the same defs without the claim, in the same kind of namespace"
    (is (= :lazy (shape (analyzed-root "(defn f [x] x)" "un.lazy-e"))))))

(deftest the-rule-says-why
  (let [src (slurp "src/vs/analyzer.vs")
        i (str/index-of src "lazy (if (and root? (not earlier?)")
        before (if (nil? i) "" (subs src (max 0 (- i 700)) i))
        line (if (nil? i) "" (subs src i (or (str/index-of src "\n" i) (count src))))]
    (is (str/includes? line "(not (cost-wants-cert? name-sym dmeta ns))") "the fifth condition is rule A's own")
    (is (str/includes? before "stays eager") "the rule's comment says why")))
