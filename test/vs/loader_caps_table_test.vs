(ns loader-caps-table-test
  "release gate G9 (docs/release-model-PLAN.md §11.2 G9, §11.3 \"Gates wired in\"): the record loaders refuse an ungranted
   capability, from the one table vs.toolchain.cap-table (src/vs/toolchain/cap_table.vs) renders, and cap-table derives
   that table from vs.toolchain.caps, the table the record cap proof (vs.toolchain.release direct-caps) reads.
   · each loader's table block is the one cap-table renders, byte for byte (c-table-text: src/engine/aot/vs-caps.h, read by
     vs-embed-native.c, so vs-boot.c, and by src/term/hosts/c/vs-embed.c; js-table-text: src/term/hosts/node/vs-caps.mjs,
     read by vs-load-node.mjs) — a table edited in one place and not the other fails here;
   · each loader applies the rule to a leaf import before any binding;
   · the rule as data (leaf-refusal): a mapped name needs its caps granted, a known name with no cap (a kernel export the
     proof reads as pure, or one that carries only a constraint label) passes, an unmapped host-bound name is refused, a
     plain leaf passes; the loaders' default grant is the runtime baseline;
   · the loaders read the proof's table (the-loader-reads-the-proofs-table): leaf-caps answers what caps/label-of and
     caps/unknown-host-name? answer, name for name.
   The rule's behaviour in the C binder is src/engine/aot/test/loader-caps.c; in the node module, src/term/hosts/node/
   vs-caps.test.mjs. Before (main 3298335813): no vs.toolchain.cap-table, no vs-caps.h / vs-caps.mjs, and no loader named
   a grant (grep -cE 'grant|caps|capabilit' → 0 in all three). Before unit 4's one table (base 9fdefce30cc): cap-table
   was a hand list beside vs.toolchain.caps; the loaders bound System/in, System/out, System/err, System/getProperty and
   wasi/fd-write, names no kernel exports, and checked no Thread/ or mmap/ name (Thread/sleep bound under any grant)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.cap-table :as ct]
            [vs.toolchain.caps :as caps]))

(def native (slurp "src/engine/aot/vs-embed-native.c"))
(def boot (slurp "src/engine/aot/vs-boot.c"))
(def embed (slurp "src/term/hosts/c/vs-embed.c"))
(def node (slurp "src/term/hosts/node/vs-load-node.mjs"))

(deftest the-loaders-carry-the-one-table
  (testing "vs-caps.h (vs-embed-native.c, vs-boot.c, vs-embed.c)"
    (is (= (ct/c-table-text) (ct/block-of (slurp "src/engine/aot/vs-caps.h")))))
  (testing "vs-caps.mjs (vs-load-node.mjs)"
    (is (= (ct/js-table-text) (ct/block-of (slurp "src/term/hosts/node/vs-caps.mjs"))))))

(defn- before? [text a b]
  (let [i (str/index-of text a) j (str/index-of text b)]
    (boolean (and i j (< i j)))))

(deftest each-loader-applies-the-rule-before-binding
  (testing "vs-embed-native.c rec_bind (the binder vs-boot.c loads every manifest module through)"
    (is (str/includes? native "#include \"vs-caps.h\""))
    (is (before? native "vs_caps_refuse(im->name, strlen(im->name), why)) return 0;" "const vsmod_export *x = img_find(look);"))
    (is (str/includes? boot "#include \"vs-embed-native.c\"")))
  (testing "vs-embed.c rec_instantiate"
    (is (str/includes? embed "#include \"../../../engine/aot/vs-caps.h\""))
    (is (before? embed "vs_caps_refuse(nn->data, nn->size, why)" "if (img_export(th, cx, caller, look, &got))")))
  (testing "vs-load-node.mjs load"
    (is (str/includes? node "import { capRefusal } from './vs-caps.mjs';"))
    (is (before? node "const no = capRefusal(im.name);" "let got = exportsOf"))))

(deftest the-rule-as-data
  (let [base ct/loader-default-grant]
    (testing "the default grant holds every name the records spell today (census: System/ wasi/ leaves)"
      (doseq [n ["System/getenv" "System/currentTimeMillis" "System/nanoTime" "System/exit" "wasi/path-read"
                 "wasi/path-write" "wasi/open" "wasi/fd-read" "wasi/close" "wasi/file-size"]]
        (is (nil? (ct/leaf-refusal n base)) n)))
    (testing "a narrower grant refuses, naming the capability"
      (is (= {:name "System/getenv" :capability "wasi:cli/environment"} (ct/leaf-refusal "System/getenv" #{"wasi:cli/stdout"}))))
    (testing "an unmapped host-bound name is refused under any grant"
      (is (= {:name "System/identityHashCode" :unknown true} (ct/leaf-refusal "System/identityHashCode" base)))
      (is (:unknown (ct/leaf-refusal "wasi/sock-open" base))))
    (testing "names the kernel does not export are unknown (vs.toolchain.caps: no kernel row, no pure export)"
      (doseq [n ["System/in" "System/out" "System/err" "System/getProperty" "wasi/fd-write" "wasi/ensure-dir"]]
        (is (:unknown (ct/leaf-refusal n base)) n)))
    (testing "Thread/sleep, slurp and the mmap/ names are in the table: checked, known"
      (is (nil? (ct/leaf-refusal "Thread/sleep" base)))
      (is (= {:name "Thread/sleep" :capability "wasi:clocks/monotonic-clock"} (ct/leaf-refusal "Thread/sleep" #{"wasi:cli/stdout"})))
      (is (= {:name "slurp" :capability "wasi:filesystem/preopens"} (ct/leaf-refusal "slurp" #{})))
      (is (nil? (ct/leaf-refusal "mmap/i32" #{})))
      (is (:unknown (ct/leaf-refusal "mmap/nope" base)))
      (is (:unknown (ct/leaf-refusal "Thread/nope" base))))
    (testing "js/: the first matching prefix decides; a pure arm passes"
      (is (= "wasi:http/outgoing-handler" (:capability (ct/leaf-refusal "js/fetch" base))))
      (is (nil? (ct/leaf-refusal "js/Array.isArray" #{}))))
    (testing "a plain leaf passes an empty grant"
      (is (nil? (ct/leaf-refusal "vs.core/conj" #{})))
      (is (nil? (ct/leaf-refusal "VS_F6" #{}))))))

(deftest the-loader-reads-the-proofs-table
  (testing "every name the loaders' table holds, and names around it, is read as vs.toolchain.caps reads it: its registry
            labels (constraint labels dropped: no grant names one), or unknown exactly where caps/unknown-host-name?"
    (doseq [n (concat (keys ct/host-names) ct/known-names
                      ["js/process.env.HOME" "js/fetch" "js/console.log" "js/Array.isArray" "System/identityHashCode"
                       "System/in" "mmap/nope" "Thread/nope" "wasi/sock-open" "vs.core/conj" "VS_F6"])]
      (is (= (if (caps/unknown-host-name? n) :unknown (set (filter string? (caps/label-of n)))) (ct/leaf-caps n)) n))))
