(ns glj-grant-test
  "Grant-restricted instantiation for the glj leg: vs.toolchain.glj-grant over vs.host/check-world! (cap-p1).
   Coordinator 6:25 PM ET NEW WORK, glj only per the 7:15 PM ET re-prioritize, shaped by John's 6:24 PM ET ruling.
   Fixtures are in test-fixtures/glj-grant/: two GOOS=wasip1 units (go1.27.3) and their grants in spawn-grant.edn.
   · the mini glj unit (hello) runs under its spawn grant. The box run is in
     docs/bazel-lanes/w4-runtime-grant/evidence/hello-under-grant.log.
   · a unit touching sockets/tcp (tcp, sock_accept) is refused at instantiation, naming wasi:sockets/tcp and the
     import that proved it. The refusal is check-world!'s missing-grant: no second checker.
   · ceiling ∩ grant must fit the budget: a spawn grant wider than the declared needs fails, naming the capability.
   · the ceiling is mapped in full, never narrowed. A module with no capability map refuses."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.glj-grant :as gg]))

(def units (:units (read-string (slurp "test-fixtures/glj-grant/spawn-grant.edn"))))
(defn- unit [k] (get units k))
(defn- bytes-of [k] (slurp-bytes (:module (unit k))))
(defn- thrown [f] (try (f) :no-throw (catch :default e (assoc (ex-data e) :message (ex-message e)))))

(def hello-proven
  #{"wasi:cli/environment" "wasi:cli/exit" "wasi:cli/stderr" "wasi:cli/stdout" "wasi:clocks/monotonic-clock"
    "wasi:clocks/wall-clock" "wasi:filesystem/preopens" "wasi:filesystem/types" "wasi:io/poll" "wasi:io/streams"
    "wasi:random/random"})

(deftest the-ceiling-is-the-full-reach
  (testing "hello: Go's wasip1 runtime as linked for the unit, 16 imports, 11 capabilities"
    (let [c (gg/ceiling (bytes-of :hello))]
      (is (= 16 (count (:imports c))))
      (is (= hello-proven (:proven c)))))
  (testing "tcp: 20 imports; sock_accept adds wasi:sockets/tcp + udp and fd_read adds stdin. Mapped, not narrowed."
    (let [c (gg/ceiling (bytes-of :tcp))]
      (is (= 20 (count (:imports c))))
      (is (contains? (set (:imports c)) "wasi_snapshot_preview1/sock_accept"))
      (is (= (into hello-proven #{"wasi:cli/stdin" "wasi:sockets/tcp" "wasi:sockets/udp"}) (:proven c)))))
  (testing "a module with no capability map refuses"
    (is (= :glj-grant/no-map (:type (thrown (fn [] (gg/ceiling (apply str (map char [0 97 115 109 1 0 0 0]))))))))))

(deftest the-mini-unit-runs-under-its-grant
  (let [u (unit :hello)
        r (gg/instantiate! (bytes-of :hello) (:grant u) (:budget u))]
    (testing "every import is supplied; shipped proven = ceiling ∩ grant = the whole ceiling, inside the budget"
      (is (= 16 (count (:supplied r))))
      (is (= hello-proven (:proven r)))
      (is (every? (fn [x] (or (contains? (gg/granted (:budget u)) x) (= x "wasi:io/poll"))) (:proven r))))
    (testing "the wasmtime world is the grant: one preopen, no env passthrough, no listener"
      (is (= ["--dir" ".::/"] (:wasmtime-args r)))
      (is (not-any? (fn [a] (= a "--tcplisten")) (:wasmtime-args r))))))

(deftest a-unit-touching-sockets-tcp-is-refused-by-name
  (let [u (unit :tcp)
        e (thrown #(gg/instantiate! (bytes-of :tcp) (:grant u) (:budget u)))]
    (testing "refused at instantiation, before anything runs, naming the capability and the import"
      (is (= :glj-grant/refused (:type e)))
      (is (= "wasi:sockets/tcp" (:capability e)))
      (is (= "wasi_snapshot_preview1/sock_accept" (:import e)))
      (is (= ["wasi_snapshot_preview1/sock_accept"] (:refused e)))
      (is (str/includes? (:message e) "wasi:sockets/tcp"))
      (is (str/includes? (:message e) "proved by wasi_snapshot_preview1/sock_accept")))
    (testing "the refusal is vs.host/check-world!'s own missing-grant (no second checker)"
      (is (= "missing-grant" (:code e)))
      (is (contains? (:required e) "wasi:sockets/tcp"))
      (is (not (contains? (:granted e) "wasi:sockets/tcp"))))))

(deftest grant-and-budget
  (let [u (unit :tcp)
        net-grant (assoc (:grant u) :net {:tcp true})]
    (testing "a spawn grant wider than the declared needs: ceiling ∩ grant ⊄ budget fails, naming the capability"
      (let [e (thrown #(gg/instantiate! (bytes-of :tcp) net-grant (:budget u)))]
        (is (= :glj-grant/over-budget (:type e)))
        (is (= "wasi:sockets/tcp" (:capability e)))
        (is (= "missing-grant" (:code e)))))
    (testing "declared and granted: the tcp unit instantiates with a listener and nothing more"
      (let [r (gg/instantiate! (bytes-of :tcp) net-grant net-grant)]
        (is (= 20 (count (:supplied r))))
        (is (contains? (:proven r) "wasi:sockets/tcp"))
        (is (= ["--dir" ".::/" "--tcplisten" "127.0.0.1:0"] (:wasmtime-args r)))))
    (testing "the grant does not stretch to the runtime: hello without :random is refused at random_get"
      (let [h (unit :hello)
            e (thrown #(gg/instantiate! (bytes-of :hello) (dissoc (:grant h) :random) (:budget h)))]
        (is (= "wasi:random/random" (:capability e)))
        (is (= "wasi_snapshot_preview1/random_get" (:import e)))))))

(deftest one-checker
  (let [src (slurp "src/vs/toolchain/glj_grant.vs")]
    (testing "glj-grant defines no checker of its own; both inclusions go through vs.host/check-world!"
      (is (not (str/includes? src "(defn check-world!")))
      (is (= 2 (count (re-seq #"\(host/check-world! " src))))
      (is (str/includes? src "roots/field-caps")))))
