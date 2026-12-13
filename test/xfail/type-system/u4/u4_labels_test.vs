;; vs-test-timeout: 300
;; gaps: TS-U4.2
(ns u4-labels-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.2, §2.3, §2.10) — capability rows in records.
   TS-U4.1 (the host-name table) turned green at step 1 and moved to test/vs/u4_labels_test.vs; its three deftests left
   this file in that commit. What stays is red until step 3 (unit 3's effect rows, unit 1's ty-summary):
   a definition reaches what the host names, protocol methods and frame ops it calls reach, and a string constant
   spelled like a host name is not a reach.
   TS-U4.2 (G1): a definition's row is written into its record inside the digest that dependents' stamps name, and
   the records check refuses a record whose caps line is missing or does not recompute.
   Red today: vs.analyzer/caps-compile-check (U1 §6: unit 4's compile functions are analyzer.vs caps- functions) does
   not exist, and no record carries a caps line. The records check's own deftests (an-honest-records-tree-checks,
   a-record-whose-caps-line-lies-is-refused, a-record-without-a-caps-line-is-stale) need no compile: they turned green
   with vs.toolchain.caps/check-rows! and record-lines and moved to test/vs/u4_labels_test.vs in that commit."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.analyzer :as an]
            [vs.cap :as cap]
            [vs.toolchain.caps :as caps]
            [vs.toolchain.release :as rel]
            [vs.toolchain.records :as records]))

(defn- thrown-msg [f] (try (f) nil (catch Exception e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

;; ── rows, through the compile ────────────────────────────────────────────────────────────────────────────────────────

(def src-reach
  (str "(ns u4l.reach)\n"
       "(defn rd [p] (slurp p))\n"
       "(defn nap [] (Thread/sleep 1))\n"
       "(defn pr1 [fd] (wasi/pread! fd 0 0 0))\n"
       "(defn via [p] (rd p))\n"
       "(defn s [] \"System/getenv\")\n"
       "(defn plain [x] (inc x))\n"))

(def reach (:rows (an/caps-compile-check src-reach {})))

(deftest slurp-and-thread-sleep-are-reach
  (is (contains? (:caps (get reach "u4l.reach/rd")) "wasi:filesystem/types"))
  (is (contains? (:caps (get reach "u4l.reach/nap")) "wasi:clocks/monotonic-clock"))
  (is (contains? (:caps (get reach "u4l.reach/pr1")) "wasi:filesystem/types"))
  (testing "a caller reaches what its callee reaches, with the path that reached it"
    (is (contains? (:caps (get reach "u4l.reach/via")) "wasi:filesystem/types"))
    (is (= ["u4l.reach/via" "u4l.reach/rd" "slurp"] (get-in reach ["u4l.reach/via" :path "wasi:filesystem/types"]))))
  (testing "a pure definition's row is empty"
    (is (= #{} (:caps (get reach "u4l.reach/plain"))))))

(deftest a-string-constant-is-not-a-reach
  (is (= #{} (:caps (get reach "u4l.reach/s")))))

(def src-proto
  (str "(ns u4l.proto (:require [vs.cap :as cap] [vs.host :as host]))\n"
       "(defn env [e] (cap/get-environment e))\n"
       "(defn kv [k] (host/value! [:kv :get \"\" k]))\n"
       "(defn any-op [op] (host/op! op))\n"))

(def proto (:rows (an/caps-compile-check src-proto {})))

(deftest a-protocol-method-and-a-frame-op-carry-their-labels
  (testing "a vs.cap protocol method carries its protocol's :capability (vs.cap/protocols), not its implementations'"
    (is (= #{"wasi:cli/environment"} (:caps (get proto "u4l.proto/env")))))
  (testing "a frame op with a literal family carries that family's caps (build_proof.vs frame-caps)"
    (is (= #{"wasi:keyvalue/store"} (:caps (get proto "u4l.proto/kv")))))
  (testing "a frame op whose family is not a literal carries every family's caps"
    (is (contains? (:caps (get proto "u4l.proto/any-op")) "vsx:host"))
    (is (contains? (:caps (get proto "u4l.proto/any-op")) "wasi:http/outgoing-handler"))
    (is (contains? (:caps (get proto "u4l.proto/any-op")) "wasi:filesystem/types"))))

(def src-cmp
  (str "(ns u4l.cmp)\n"
       "(defn rd-cmp [a b] (slurp \"x\") 0)\n"
       "(defn m1 [] (sorted-map-by (fn [a b] (slurp \"x\") 0) 1 2))\n"
       "(defn m2 [] (sorted-map-by rd-cmp 1 2))\n"
       "(defn s1 [] (sorted-set-by rd-cmp 1))\n"
       "(defn m0 [] (sorted-map-by compare 1 2))\n"))

(def cmp (:rows (an/caps-compile-check src-cmp {})))

(deftest a-comparator-is-a-reach
  (testing "a comparator handed to sorted-map-by or sorted-set-by adds its row where it is handed over (U4 §3.2 item 5)"
    (is (contains? (:caps (get cmp "u4l.cmp/m1")) "wasi:filesystem/types"))
    (is (contains? (:caps (get cmp "u4l.cmp/m2")) "wasi:filesystem/types"))
    (is (contains? (:caps (get cmp "u4l.cmp/s1")) "wasi:filesystem/types")))
  (testing "a pure comparator adds nothing"
    (is (= #{} (:caps (get cmp "u4l.cmp/m0"))))))

;; ── TS-U4.2: rows in records (G1) ────────────────────────────────────────────────────────────────────────────────────

(deftest rows-are-in-records
  (let [ls (caps/record-lines (get reach "u4l.reach/via"))]
    (is (has-sub ls "caps wasi:filesystem/preopens wasi:filesystem/types\n"))
    (is (has-sub ls "caps-path wasi:filesystem/types u4l.reach/via u4l.reach/rd slurp\n"))
    (testing "an empty row is still written"
      (is (has-sub (caps/record-lines (get reach "u4l.reach/plain")) "caps\n")))
    (testing "the lines are inside record-digest (records.vs leaves out only layout, minter and order lines)"
      (let [base "vs-record 1\nname u4l.reach/via\n"]
        (is (not= (records/record-digest (str base ls)) (records/record-digest (str base "caps\n"))))))))
