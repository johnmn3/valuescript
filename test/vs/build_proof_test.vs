(ns build-proof-test
  "vs.toolchain.build-proof (Bazel build-out W1-D), the Layer-2 import proof checker, pinned on the tree's
   own fixtures: hello.wasm (a WASI program — the preview1 table end to end), tiny.wasm (every import kind,
   all of THE LINK's env module) and kernel.wasm (a lone memory import), plus two modules doctored in the
   test by splicing one import entry into hello.wasm's import section: an unmapped import (acme/track)
   must be collected as unknown and make prove-module! refuse with it named; a vs.host frame import
   (timer.now) must land on its family's interfaces. The tables themselves are pinned against the vs.cap
   registry: a table value that is not a registry key is a checker bug. Fixtures are read relative to the
   working directory, as the toolchain-wasm suite reads them."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.build-proof :as proof]))

(b/init-bytes!)

(defn- fixture [f]
  (try (slurp (str "vs/toolchain/fixtures/" f))
       (catch Exception e (slurp (str "toolchain/fixtures/" f)))))

(defn- fixture-bin [f]
  (try (slurp-bytes (str "vs/toolchain/fixtures/" f))
       (catch Exception e (slurp-bytes (str "toolchain/fixtures/" f)))))

(deftest tables-name-registry-capabilities
  (testing "every capability the mapping tables can prove is a key of the vs.cap registry"
    (is (every? (fn [c] (contains? cap/capabilities c))
                (mapcat (fn [e] (val e)) proof/preview1-caps)))
    (is (every? (fn [c] (contains? cap/capabilities c))
                (mapcat (fn [e] (val e)) proof/frame-caps)))))

(deftest hello-module
  (let [p (proof/prove-module (fixture-bin "hello.wasm"))]
    (testing "hello's imports are all wasi_snapshot_preview1; none unknown"
      (is (= 13 (count (:imports p))))
      (is (every? (fn [r] (= "wasi_snapshot_preview1" (:module r))) (:imports p)))
      (is (= [] (:unknown p))))
    (testing "the proven set is exactly the preview1 table's union over hello's imports"
      (is (= #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stdin" "wasi:cli/stdout"
               "wasi:cli/stderr" "wasi:clocks/monotonic-clock" "wasi:clocks/wall-clock"
               "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams"}
             (:proven p))))))

(deftest tiny-and-kernel-modules
  (testing "tiny: every import kind, all of the link universe's env module — nothing proven, nothing unknown"
    (let [p (proof/prove-module (fixture "tiny.wasm"))]
      (is (= 7 (count (:imports p))))
      (is (every? (fn [r] (= :link (:class r))) (:imports p)))
      (is (= #{} (:proven p)))
      (is (= [] (:unknown p)))))
  (testing "kernel: a lone env/memory import"
    (let [p (proof/prove-module (fixture-bin "kernel.wasm"))]
      (is (= [{:module "env" :name "memory" :kind 2 :class :link :caps #{}}] (:imports p)))
      (is (= #{} (:proven p))))))

(defn- u-str
  "the byte string of a vector of byte values (wasm/enc-u's output). Built through vs.toolchain.bytes:
   (str (char 241)) is two bytes in a VS string, so a LEB128 re-encoded through char corrupts the module —
   measured: the spliced module's section walk derailed (section sizes overrun the module)."
  [v]
  (b/bytes-of-ints v))

(defn- splice-import
  "the module s with one more import entry appended to its import section: module, name, kind 0 (func),
   type 0. The section is rebuilt (count + 1, size re-encoded), the rest of the module byte-identical."
  [s module name]
  (let [m (wasm/parse s)
        sec (first (filter (fn [x] (= 2 (first x))) (:sections m)))
        cstart (nth sec 1) cend (nth sec 2) hdr (nth sec 3)
        cnt (wasm/uleb s cstart)
        entry (b/join-bytes [(b/byte-str (count module)) module (b/byte-str (count name)) name
                             (b/byte-str 0) (b/byte-str 0)])
        content (b/join-bytes [(u-str (wasm/enc-u (+ cnt 1))) (subs s (wasm/leb-end s cstart) cend) entry])]
    (b/join-bytes [(subs s 0 hdr) (b/byte-str 2) (u-str (wasm/enc-u (count content))) content
                   (subs s cend)])))

(deftest unknown-import-fails
  (let [s (fixture "hello.wasm")
        doctored (splice-import s "acme" "track")
        p (proof/prove-module doctored)]
    (testing "the doctored import is collected as unknown, never dropped; the rest still proves"
      (is (= ["acme/track"] (mapv (fn [r] (str (:module r) "/" (:name r))) (:unknown p))))
      (is (= (:proven (proof/prove-module s)) (:proven p))))
    (testing "prove-module! refuses, naming the unknown import"
      (let [e (try (proof/prove-module! doctored) nil (catch Exception e e))]
        (is (some? e))
        (is (= ["acme/track"] (:unknown (ex-data e))))))))

(deftest frame-import
  (testing "a vs.host frame import lands on its family's interfaces (capability plan §8.1)"
    (let [p (proof/prove-module (splice-import (fixture "hello.wasm") "vs.host" "timer.now"))]
      (is (= [] (:unknown p)))
      (is (contains? (:proven p) "wasi:clocks/wall-clock"))
      (is (contains? (:proven p) "wasi:clocks/monotonic-clock")))))

(deftest teavm-gc-module
  ;; W4-A: a TeaVM 0.14 wasm-gc module (bazel/rules_vs/teavm/testdata/probe, built by the fork at atom.broker
  ;; lane-m/teavm-c1-j6 @ 8023e82a; sha256 7e4901403cb0794fad81dcc6996868a377d8a6629c073dd67be473aa641a0f73).
  ;; Before parse-imports the proof refused it ("const-expr opcode 0 not handled", in a section it never needs).
  (testing "the TeaVM table names only registry capabilities"
    (is (every? (fn [c] (contains? cap/capabilities c)) (mapcat (fn [e] (val e)) proof/teavm-caps))))
  (let [p (proof/prove-module (fixture-bin "teavm-probe.wasm"))]
    (testing "25 imports (24 functions + env.memory), none unknown"
      (is (= 25 (count (:imports p))))
      (is (= 24 (count (filter (fn [r] (= 0 (:kind r))) (:imports p)))))
      (is (= [] (:unknown p))))
    (testing "proven: the clock (teavmDate), stdout (teavmConsole) and the JSO host door — no filesystem"
      (is (= #{"wasi:clocks/wall-clock" "wasi:cli/stdout" "vsx:host"} (:proven p))))))

(deftest teavm-real-fixture
  ;; the §4.2 fixture mini.TimeFiles on the TeaVM leg (fork 0068983c): 122,848 bytes, sha256 da4e62f8…
  (let [p (proof/prove-module (fixture-bin "teavm-timefiles.wasm"))]
    (is (= 25 (count (:imports p))))
    (is (= [] (:unknown p)))
    (is (= #{"wasi:clocks/wall-clock" "wasi:cli/stdout" "vsx:host"} (:proven p)))))
