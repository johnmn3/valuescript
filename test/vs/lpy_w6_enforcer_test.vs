;; vs-test-timeout: 180
(ns lpy-w6-enforcer-test
  "W4-D: the W6 enforcer named in //:mini_paths :lpy :grant is real. vs.host/check-world! — the one 3-arity
   explicit-grant API (claude/bazel-w6-prep @ c7a125b1ab) — checks the :lpy runtime's full import reach (its
   ceiling, John 6:04 PM ET) against the spawn grant as Roots at instantiation: the narrowed python.wasm
   (aa68165b…, reach 4) passes and every granted name is inside the 5-name budget; the full-reach rehearsal
   python.wasm (739110bc…, reach 14) is refused by name. The caps.modules.edn :grant names both layers."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as host]
            [vs.host.roots :as roots]))

(defn- slurp-try [a] (try (slurp a) (catch Exception e (slurp (str "/" a)))))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def modules (read-string (slurp-try "test-fixtures/build/mini/caps.modules.edn")))
(def lpy-row (get-in modules ["//:mini_paths" :lpy]))
(def budget (get-in lpy-row [:grant :caps]))
(def narrowed (:proven (read-string (slurp-try "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-narrowed-ceiling.edn"))))
(def full (:proven (read-string (slurp-try "docs/bazel-lanes/w4-basilisp/evidence/python.wasm-ceiling.edn"))))

;; the :lpy spawn grant in §6.1 grant-EDN form, as vs.host Roots express it: a preopened dir and the clocks.
;; (wasi:io/streams is in the budget but Roots grant it only with cli stdio — see the stdio note in the test.)
(def spawn-grant {:dirs {"/tmp/mini" {:guest "/data" :perms :read-write}} :clock :system})

(defn- thrown [f] (try (f) nil (catch Exception e e)))

(deftest grant-record-names-both-layers
  (testing "the :grant is the 5-name budget, enforced, naming the W6 check and the narrowed runtime"
    (is (= 5 (count budget)))
    (is (true? (get-in lpy-row [:grant :enforced])))
    (is (has-sub (get-in lpy-row [:grant :enforcer]) "vs.host/check-world!"))
    (is (has-sub (get-in lpy-row [:grant :enforcer]) "c7a125b1ab"))
    (is (has-sub (get-in lpy-row [:grant :enforcer]) "aa68165b"))
    (is (= "aa68165b1d7c34553b08fd1af85f3d87ee98877ccfee23e4ad4bb763a9b8acaf" (get-in lpy-row [:pin :sha256])))))

(deftest w6-check-world-admits-the-narrowed-runtime
  (testing "check-world! (required grant served-ops) passes the narrowed runtime's whole reach"
    (is (= 4 (count narrowed)))
    (let [have (host/check-world! narrowed spawn-grant #{})]
      (is (every? (fn [c] (contains? have c)) narrowed))
      (testing "and the Roots grant itself stays inside the budget (grant ⊆ budget)"
        (is (every? (fn [c] (contains? budget c)) have))))))

(deftest w6-check-world-refuses-the-full-reach-runtime
  (testing "the full-reach python.wasm under the same grant is refused at instantiation, by name"
    (is (= 14 (count full)))
    (let [e (thrown (fn [] (host/check-world! full spawn-grant #{})))]
      (is (some? e))
      (is (= "missing-grant" (:code (ex-data e))))
      (is (not (contains? budget (:capability (ex-data e)))))
      (println "lpy-w6-enforcer: full-reach refusal:" (ex-message e)))))

(deftest stdio-note
  (testing "Roots grant wasi:io/streams only together with cli stdio, which is outside the :lpy budget"
    (let [with-stdio (roots/granted-caps (roots/as-roots (assoc spawn-grant :stdio :inherit)))]
      (is (contains? with-stdio "wasi:io/streams"))
      (is (some (fn [c] (not (contains? budget c))) with-stdio)))))
