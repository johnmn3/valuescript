(ns w6b-teavm-rehearsal-test
  ;; vs-test-timeout: 600
  "W6-B live-gate rehearsal (IMPL-PLAN §5 W6-B, §2.1, §3.6; Coordinator 2026-11-29 10:16 PM / 11:02 PM ET): a
   TeaVM-built action dispatched through vs.build-dispatch, in-guest, under its grant.

   THE ACTION. teavm_library's action 4 (W4-A, cohost, claude/bazel-w4-teavm-b @ 1128747c21): over the TeaVM
   wasm-gc module of //:mini_java_teavm (toolchain/fixtures/teavm-timefiles.wasm, sha256 da4e62f8…, fetched, not
   rebuilt), the shim index and the Layer-1 inferred caps (bazel/rules_vs/tools/teavm_shim.vs). The in-guest body
   is that tool's code (vs.toolchain.build-tags-java read-table → module-imports → shim-index → infer → render),
   run by d/dispatch-action's :guest case under the action's compile grant (read inputs / write outputs, §3.6).

   DIRECT RUN. `bin/vs run bazel/rules_vs/tools/teavm_shim.vs toolchain/fixtures/teavm-timefiles.wasm
   //:mini_java_teavm src/vs/toolchain/build_tags_java.edn <shim> <caps>` wrote test-fixtures/build/w6b/direct/
   (run.log): byte-equal to cohost's expected/ (shim 46f3087f…, caps 7ea8a0ac…). The dispatched outputs must equal
   those bytes.

   OUT-OF-GRANT. (1) Running the TeaVM program itself: its tool world is the module's own inferred caps (read from
   the action's caps output). That includes vsx:host (org.teavm.jso, the JS host bridge), which no WASI session
   can grant, so the route refuses by name and falls back to host Bazel. (2) The same shim action under a session
   with no filesystem grant is refused naming wasi:filesystem. In both cases the body never runs."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [clojure.edn :as edn]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-tags-java :as tags]
            [vs.build-dispatch :as d]))

(b/init-bytes!)

(defn- first-ok [read paths]
  (loop [ps paths]
    (when (empty? ps) (throw (ex-info (str "fixture not found: " (first paths)) {:paths paths})))
    (let [v (try (read (first ps)) (catch :default _ nil))]
      (if v v (recur (rest ps))))))

(defn- repo-text [p] (first-ok slurp [p (str "../" p)]))
(defn- repo-bytes [p] (first-ok slurp-bytes [p (str "../" p)]))

(def label "//:mini_java_teavm")
(def shim-out "mini_java_teavm.teavm.shim.edn")
(def caps-out "mini_java_teavm.teavm.caps.edn")

;; the TeaVM output and the table, as the action's inputs (cohost's W4-A, fetched)
(def inputs {:wasm (repo-bytes "toolchain/fixtures/teavm-timefiles.wasm")
             :table (repo-text tags/table-path)
             :label label})

;; the direct run's outputs (teavm_shim.vs, a separate process) and cohost's checked-in expected/
(def direct {shim-out (repo-text (str "test-fixtures/build/w6b/direct/" shim-out))
             caps-out (repo-text (str "test-fixtures/build/w6b/direct/" caps-out))})
(def expected {shim-out (repo-text (str "bazel/rules_vs/examples/miniature/expected/" shim-out))
               caps-out (repo-text (str "bazel/rules_vs/examples/miniature/expected/" caps-out))})

(defn teavm-shim-body
  "teavm_shim.vs's code as an in-guest tool body: inputs {:wasm :table :label} → {shim-file text, caps-file text}"
  [r in]
  (let [table (tags/read-table (:table in))
        imports (tags/module-imports (:wasm in))
        index (tags/shim-index (:label in) imports table)
        inf (tags/infer index table)]
    (when (seq (:findings inf)) (throw (ex-info "teavm-shim findings" {:findings (:findings inf)})))
    {shim-out (tags/render index)
     caps-out (tags/render (assoc inf :label (:label in) :leg :teavm))}))

;; the session: a build session over the workspace — fs, clocks, stdio; no network, no JS host
(def session-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}} :stdio :pipe :clock :system})
;; the action's grant: read inputs / write outputs only (§3.6)
(def compile-grant {:dirs {"/ws" {:guest "/ws" :perms :read-write}}})

(def shim-action
  {:label label :tool {:id :teavm-shim :world #{:fs}} :grant compile-grant :run teavm-shim-body})

(defn- dispatch [opts entry]
  (let [ch (d/atom-channel)
        res (d/dispatch-action opts ch entry)]
    {:res res :notes (d/channel-notes ch)}))

(def cache-miss-bep
  "{\"id\":{\"actionCompleted\":{}},\"action\":{\"label\":\"//:mini_java_teavm\",\"success\":true,\"strategy\":\"remote\"},\"completed\":{\"success\":true,\"importantOutput\":[{\"name\":\"mini_java_teavm.teavm/classes.wasm\"}]}}\n")

(deftest direct-run-equals-cohost-expected
  (is (= expected direct)))

(deftest teavm-action-in-guest-through-dispatch-equals-direct
  (let [{:keys [res notes]} (dispatch {:guest-actions {label shim-action} :session-grant session-grant
                                       :inputs (fn [e] inputs)}
                                      {:label label :key "k-teavm-shim"})]
    (is (= :guest (d/route-of {:guest-actions {label shim-action}} {:label label})))
    (is (= {:outcome :built :tier 1 :route :guest} (select-keys res [:outcome :tier :route])))
    (is (= direct (:outputs res)))
    (is (= (get direct shim-out) (get (:outputs res) shim-out)))
    (is (= (get direct caps-out) (get (:outputs res) caps-out)))
    (is (= [] (filterv (fn [n] (= :refused (:kind n))) notes)))))

(deftest teavm-action-runs-under-its-grant
  (let [prev cap/*roots*
        seen (atom nil)
        act (assoc shim-action :run (fn [r in] (reset! seen (roots/granted-caps cap/*roots*)) (teavm-shim-body r in)))
        res (d/run-action session-grant act inputs)]
    (is (= :guest (:route res)))
    (is (= #{"wasi:filesystem/types" "wasi:filesystem/preopens"} @seen))
    (is (= ["fs"] (:host-ops res)))
    (is (= direct (:outputs res)))
    (is (identical? prev cap/*roots*))))

(deftest in-guest-teavm-action-is-deterministic
  (is (= (:outputs (d/run-action session-grant shim-action inputs))
         (:outputs (d/run-action session-grant shim-action inputs)))))

;; OUT-OF-GRANT 1: the TeaVM program itself; its world is the action's own inferred caps output
(def program-world (get-in (edn/read-string (get direct caps-out)) [:caps :teavm]))

(def program-ran (atom false))
(def program-action
  {:label "//:mini_java_teavm.run" :tool {:id :teavm-program :world program-world} :grant compile-grant
   :run (fn [r in] (reset! program-ran true) {})})

(def vsx-verbatim
  "this action can't run in-guest: its tool needs vsx:host, session grant has none — dispatching to host Bazel")

(deftest teavm-program-world-is-its-inferred-caps
  (is (= #{"vsx:host" "wasi:cli/stdout" "wasi:clocks/wall-clock"} program-world)))

(deftest out-of-grant-teavm-program-refused-by-name
  (reset! program-ran false)
  (let [e (try (d/run-action session-grant program-action {}) nil (catch :default e e))
        data (ex-data e)]
    (is (= vsx-verbatim (ex-message e)))
    (is (= "grant-refusal" (:code data)))
    (is (= "vsx:host" (:capability data)))
    (is (= :session (:stage data)))
    (is (= "//:mini_java_teavm.run" (:label data)))
    (is (= false @program-ran))))

(deftest out-of-grant-teavm-program-falls-back-to-host-dispatch
  (reset! program-ran false)
  (let [{:keys [res notes]} (dispatch {:guest-actions {"//:mini_java_teavm.run" program-action}
                                       :session-grant session-grant :bep-for (fn [e] cache-miss-bep)}
                                      {:label "//:mini_java_teavm.run" :key "k-teavm-run"})
        refused (filterv (fn [n] (= :refused (:kind n))) notes)]
    (is (= :host (:route res)))
    (is (= 3 (:tier res)))
    (is (= 1 (count refused)))
    (is (= "vsx:host" (:capability (first refused))))
    (is (= vsx-verbatim (:log (first refused))))
    (is (= false @program-ran))))

;; OUT-OF-GRANT 2: the shim action under a session with no filesystem grant
(deftest teavm-action-refused-without-fs-naming-the-capability
  (let [g {:stdio :pipe :clock :system}
        e (try (d/run-action g shim-action inputs) nil (catch :default e e))
        data (ex-data e)]
    (is (= "grant-refusal" (:code data)))
    (is (str/starts-with? (str (:capability data)) "wasi:filesystem/"))
    (is (= "this action can't run in-guest: its tool needs wasi:filesystem, session grant has none — dispatching to host Bazel"
           (ex-message e)))))
