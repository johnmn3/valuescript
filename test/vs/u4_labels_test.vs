;; vs-test-timeout: 300
(ns u4-labels-test
  "Unit 4, step 1 (docs/type-system/U4-capabilities.md §2.2; release-model §11 G2) — TS-U4.1: THE HOST-NAME TABLE.
   Every host export of the kernel (src/vs/kernel/wasm/program_runtime.vs `prog:` rows) has a label in ONE table,
   vs.toolchain.caps/host-vars, or is declared pure with a reason; the kernel's rows are what the port's own WASI calls
   derive, so a port edit that moves a row turns this file red until the table is regenerated:

     bin/vs run toolchain/caps-table.vs write

   which rewrites the block between BEGIN KERNEL-TABLE and END KERNEL-TABLE of src/vs/toolchain/caps.vs.

   Moved here from test/xfail/type-system/u4/u4_labels_test.vs in the commit that turned these deftests green; that
   file keeps TS-U4.2 (rows in records), red until unit 3's effect rows land. Two things changed on the way, each
   because the implementation showed the skeleton wrong: the table's namespace is vs.toolchain.caps (U1 §6 gives the
   compile-side functions to analyzer.vs under a caps- prefix, so no vs.types.caps exists), and the derivation is run
   once (`derive-kernel`, 12.9 s over both ports, MEASURED 2026-12-11) and read by every deftest. Before:
   release.vs's name table (host-names, host-prefixes [\"System/\" \"wasi/\"]) had no slurp, spit, sleep,
   Thread/sleep, wasi/pread!, wasi/fd-ready? or mmap/ names, so a record naming one passed unchecked."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.toolchain.caps :as caps]
            [vs.toolchain.records :as records]))

(defn- thrown-msg [f] (try (f) nil (catch Exception e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

;; ── TS-U4.1: the table covers the kernel ───────────────────────────────────────────────────────────────────────────────

(def runtime-src (slurp-try "src/vs/kernel/wasm/program_runtime.vs"))
(def boot-src (slurp-try "src/vs/kernel/wasm/boot.vs"))

(def exported-all
  "every prog: export name, an arity suffix dropped (the vs.core/rt-* rows carry none)"
  (into #{} (map (fn [[_ nm]] (if-let [m (re-matches #"(.+)/[0-9]+" nm)] (second m) nm))
                 (re-seq #"\{:export \"prog:([^\"]+)\"" runtime-src))))

(def exported
  "the export names outside the vs. and clojure. namespaces"
  (into #{} (remove (fn [nm] (or (str/starts-with? nm "vs.") (str/starts-with? nm "clojure."))) exported-all)))

(defn- prefixed? [nm] (some (fn [p] (str/starts-with? nm p)) caps/host-prefixes))

(def derived (caps/derive-kernel runtime-src boot-src))

(deftest every-kernel-host-export-has-a-label
  (testing "the scan found the kernel's host rows (a guard on the scan itself)"
    (is (contains? exported "System/getenv"))
    (is (contains? exported "wasi/path-read"))
    (is (contains? exported "mmap/reserve!"))
    (is (= exported-all (:exports derived)) "the derivation reads the same prog: rows as this file's own scan"))
  (testing "every host-prefixed export is labelled or declared pure: exactly one of the two"
    (doseq [nm (filter prefixed? exported)]
      (is (not= (contains? caps/host-vars nm) (contains? caps/pure-exports nm)) nm)))
  (testing "the bare host rows are labelled (release.vs's table missed them)"
    (doseq [nm ["slurp" "spit" "sleep" "Thread/sleep" "wasi/pread!" "wasi/fd-ready?"]]
      (is (contains? caps/host-vars nm) nm)))
  (testing "no entry names what the kernel does not export: a declared list fails when it goes stale"
    (doseq [nm (concat (keys caps/kernel-labels) (keys caps/pure-exports))]
      (is (contains? exported-all nm) (str nm " is not a prog: export of program_runtime.vs")))))

(deftest the-kernel-table-is-derived
  (testing "the committed table is what the kernel ports' WASI calls derive (stale = red)"
    (is (= caps/kernel-labels (:labels derived)))
    (is (= [] (caps/table-problems derived))))
  (testing "println's writer reaches stdout through the kernel, and a known fd is not the filesystem"
    (is (contains? (caps/label-of "vs.core/rt-write") "wasi:cli/stdout"))
    (is (not (contains? (caps/label-of "vs.core/rt-write") "wasi:filesystem/types"))))
  (testing "a read through a path the row opened itself is the filesystem, not stdin (a declared override)"
    (is (= #{"wasi:filesystem/types" "wasi:filesystem/preopens"} (caps/label-of "slurp")))
    (is (= #{"wasi:filesystem/types" "wasi:filesystem/preopens"} (caps/label-of "wasi/path-read"))))
  (testing "the derivation, not a hand list, gives the host-prefixed rows"
    (is (= #{"wasi:cli/environment"} (get caps/kernel-labels "System/getenv")))
    (is (contains? (get caps/kernel-labels "wasi/path-read") "wasi:filesystem/types")))
  (testing "a clock id that is a constant is that clock only"
    (is (= #{"wasi:clocks/wall-clock"} (get caps/kernel-labels "System/currentTimeMillis")))
    (is (= #{"wasi:clocks/monotonic-clock"} (get caps/kernel-labels "System/nanoTime"))))
  (testing "sleep is the monotonic clock's poll (a declared override drops the wall clock)"
    (is (= #{"wasi:clocks/monotonic-clock" "wasi:io/poll"} (caps/label-of "Thread/sleep")))
    (is (= (caps/label-of "sleep") (caps/label-of "Thread/sleep"))))
  (testing "the mmap rows carry the raw-memory constraint label and no registry name"
    (is (= #{:vs/raw-memory} (caps/label-of "mmap/reserve!"))))
  (testing "every override names a live export"
    (doseq [nm (keys caps/kernel-label-overrides)]
      (is (has-sub runtime-src (str "{:export \"prog:" nm)) nm)))
  (testing "a ground row reaches what its prog: row reaches (the second surface a name is served on)"
    (is (contains? (:ground derived) "slurp"))
    (is (contains? (:ground derived) "spit"))))

(deftest labels-come-from-the-registry
  (testing "every label is a registry name or a declared constraint label"
    (doseq [[nm ls] caps/host-vars l ls]
      (is (or (contains? cap/capabilities l) (contains? caps/constraint-labels l)) (str nm " -> " l))))
  (is (= #{"wasi:cli/environment"} (caps/label-of "System/getenv")))
  (is (= #{"wasi:cli/exit"} (caps/label-of "System/exit")))
  (is (nil? (caps/label-of "map")))
  (testing "an unmapped name under a host prefix is refused, never passed"
    (is (has-sub (thrown-msg #(caps/label-of "System/loadLibrary")) "System/loadLibrary"))
    (is (has-sub (thrown-msg #(caps/label-of "Thread/interrupt")) "Thread/interrupt"))
    (is (has-sub (thrown-msg #(caps/label-of "mmap/unmap!")) "mmap/unmap!"))
    (is (has-sub (thrown-msg #(caps/label-of "wasi/fd-write")) "wasi/fd-write") "release.vs listed it; the kernel exports no such row"))
  (testing "a declared-pure row and a js/ arm no table lists reach nothing"
    (is (nil? (caps/label-of "wasi/close")))
    (is (nil? (caps/label-of "js/parseInt")))
    (is (nil? (caps/label-of "js/Math.sin"))))
  (testing "the by-name arms: the NAME carries the label"
    (is (= #{"wasi:cli/environment"} (caps/label-of "*command-line-args*")))
    (is (= #{"wasi:cli/environment"} (caps/label-of "js/process.env.HOME")))
    (is (contains? (caps/label-of "js/process.exit") "wasi:cli/exit")))
  (testing "a vs.cap protocol method carries its protocol's capability; a frame family its families' caps"
    (is (= #{"wasi:cli/environment"} (caps/label-of "vs.cap/get-environment")))
    (is (= #{"wasi:keyvalue/store"} (caps/frame-labels :kv)))
    (is (contains? (caps/frame-labels nil) "vsx:host"))
    (is (contains? (caps/frame-labels nil) "wasi:http/outgoing-handler"))
    (is (has-sub (thrown-msg #(caps/frame-labels :nope)) "nope"))))

;; ── the derivation's own rules ───────────────────────────────────────────────────────────────────────────────────────

(defn- vals-of [text nm] (caps/const-values (read-string text) nm))

(deftest a-constant-is-refined-only-when-it-is-known
  (testing "set as a statement of the let before any other statement names it: the initial value does not count"
    (is (= #{1 2} (vals-of "(wasm/defn f [a] (wasm/let [fd 0 w 0] (wasm/set! w (g a)) (wasm/set! fd 1) (wasm/when w (wasm/set! fd 2)) (x fd)))" "fd"))))
  (testing "set only under a condition: the initial value counts"
    (is (= #{0 2} (vals-of "(wasm/defn f [a] (wasm/let [fd 0] (wasm/when a (wasm/set! fd 2)) (x fd)))" "fd"))))
  (testing "named before its first statement-level set: the initial value counts"
    (is (= #{0 1} (vals-of "(wasm/defn f [a] (wasm/let [fd 0] (x fd) (wasm/set! fd 1) (x fd)))" "fd"))))
  (testing "a parameter, a computed store, or two lets declaring the name: not known"
    (is (nil? (vals-of "(wasm/defn f [fd] (x fd))" "fd")))
    (is (nil? (vals-of "(wasm/defn f [a] (wasm/let [fd 0] (wasm/set! fd 1) (wasm/set! fd (g a)) (x fd)))" "fd")))
    (is (nil? (vals-of "(wasm/defn f [a] (wasm/let [fd 0] (wasm/set! fd 1) (wasm/let [fd 0] (x fd))))" "fd"))))
  (testing "a typed local reads the same"
    (is (= #{1} (vals-of "(wasm/defn f {:return :none} [a :- :i64] (wasm/let [t :- :i64 0 fd 0] (wasm/set! fd 1) (x fd t)))" "fd")))))

(deftest a-port-the-derivation-cannot-read-whole-is-refused
  (testing "a port with no module form, and one whose code holds a backslash, are refused, never half-read"
    (is (has-sub (thrown-msg #(caps/derive-kernel "(ns x)\n" boot-src)) "no (def module-form"))
    (is (has-sub (thrown-msg #(caps/derive-kernel "(def module-form\n  '(wasm/module (wasm/defn f [] \\a)))\n" boot-src)) "backslash")))
  (testing "a declared entry the port no longer matches is stale: an empty module imports none of kernel-modules"
    (is (has-sub (thrown-msg #(caps/derive-kernel "(def module-form\n  '(wasm/module))\n" boot-src)) "stale: kernel-modules"))))

;; ── no other kernel port reaches a host ──────────────────────────────────────────────────────────────────────────────

(def kernel-dir "src/vs/kernel/wasm")

(defn- port-names []
  (sort (filter (fn [f] (str/ends-with? f ".vs")) (or (records/list-dir kernel-dir) (records/list-dir (str "/" kernel-dir)) []))))

(deftest only-the-declared-ports-import-wasi-or-call-back
  (let [ports (port-names)
        callbacks (into {} (keep (fn [[m [k _]]] (when (vector? k) [(str m ".vs") (set k)])) caps/kernel-modules))]
    (is (< 40 (count ports)) "the listing found the kernel's ports")
    (doseq [f ports]
      (let [src (slurp-try (str kernel-dir "/" f))
            code (str/join "\n" (map (fn [l] (let [i (str/index-of l ";")] (if i (subs l 0 i) l))) (str/split-lines src)))
            wasi? (has-sub code (str "(wasm/import " caps/wasi-module "/"))
            back (set (map second (re-seq #"\(wasm/import\s+program/([^\s()\[\]]+)" code)))]
        (testing f
          (is (= (contains? caps/wasi-ports f) wasi?) "a port imports WASI exactly when wasi-ports names it")
          (cond (contains? callbacks f) (is (= (get callbacks f) back) "its program/ imports are the callbacks kernel-modules declares")
                (contains? caps/ports-above f) nil
                :else (is (empty? back) "a port below program_runtime.vs imports nothing of it")))))))
