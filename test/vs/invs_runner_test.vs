;; vs-test-timeout: 600
(ns invs-runner-test
  "W7-C PREP (close-out item 12; IMPL-PLAN §3.7 Runners, §5 W7-C): the in-VS runner. The miniature jar —
   //src/mini:mini.core packed by vs.toolchain.build-jar (claude/bazel-w7-jar-caps) from the miniature
   lockfile's proven :caps — runs in-guest under its META-INF/vs/caps.edn grant, with Roots and
   check-world! from Capability Phase 1 (claude/bazel-cap-p1). A capability outside caps.edn is refused
   BY NAME at instantiation, before anything runs."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.invs-runner :as run]))

(b/init-bytes!)

(defn- thrown [f] (try (f) nil (catch :default e e)))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(defn- slurp-try [a c]
  (try (slurp a) (catch :default e (slurp c))))

(def mini-lock
  (model/read-lock
   (slurp-try "test-fixtures/build/mini/bazel.lock.edn"
              "/test-fixtures/build/mini/bazel.lock.edn")))

(def label "//src/mini:mini.core")

;; ── a tiny module writer (fixture only; the stand-in ABI of the runner) ──────────────────────────────

(defn- bs [ints] (b/bytes-of-ints ints))
(defn- nm [s] (b/join-bytes [(b/uleb (count s)) s]))
(defn- vec-of [items] (b/join-bytes (cons (b/uleb (count items)) items)))
(defn- sec [id content] (b/join-bytes [(bs [id]) (b/uleb (count content)) content]))

(defn- module
  "imports: [[iface name typeidx] …]; types: [[params results] …] (i32 only); one defined function of
   type `ftype` with `nlocals` i32 locals and `code` (bytes, ending 0x0b), exported as \"run\""
  [types imports ftype nlocals code]
  (let [ty (vec-of (mapv (fn [[np nr]] (bs (concat [0x60 np] (repeat np 0x7f) [nr] (repeat nr 0x7f))))
                         types))
        im (vec-of (mapv (fn [[iface n t]] (b/join-bytes [(nm iface) (nm n) (bs [0 t])])) imports))
        fn-sec (vec-of [(b/uleb ftype)])
        ex (vec-of [(b/join-bytes [(nm "run") (bs [0]) (b/uleb (count imports))])])
        body (b/join-bytes [(if (= nlocals 0) (bs [0]) (bs [1 nlocals 0x7f])) code])
        cd (vec-of [(b/join-bytes [(b/uleb (count body)) body])])]
    (b/join-bytes [(bs [0 0x61 0x73 0x6d 1 0 0 0])
                   (sec 1 ty) (sec 2 im) (sec 3 fn-sec) (sec 7 ex) (sec 10 cd)])))

(def write-name "[method]output-stream.blocking-write-and-flush")

(def good-leg
  "run: now() + 1 -> write it to stdout, return it. Imports wall-clock + stdout: both in caps.edn."
  (module [[0 1] [1 0]]
          [["wasi:clocks/wall-clock@0.2.0" "now" 0] ["wasi:cli/stdout@0.2.0" write-name 1]]
          0 1
          (bs [0x10 0 0x41 1 0x6a 0x22 0 0x10 1 0x20 0 0x0b])))

(def sockets-leg
  "the same shape, but it also imports wasi:sockets/tcp — outside mini.core's caps.edn"
  (module [[0 1] [1 0]]
          [["wasi:clocks/wall-clock@0.2.0" "now" 0]
           ["wasi:sockets/tcp@0.2.0" "[method]tcp-socket.start-connect" 1]]
          0 0
          (bs [0x10 0 0x10 1 0x41 7 0x0b])))

(def i64-leg
  "imports nothing; its body uses i64.const (0x42), outside the stand-in slice"
  (module [[0 1]] [] 0 0 (bs [0x42 1 0x1a 0x41 0 0x0b])))

(defn- mini-jar [leg-bytes] (jar/pack-jar mini-lock label "mini.core" {:vs leg-bytes}))

(def manifest-vs (get-in mini-lock [:caps label :vs]))

;; ── the gate ─────────────────────────────────────────────────────────────────────────────────────────

(deftest jar-shape-consumed
  (testing "the runner reads the W7-A jar shape: caps.edn label + one :vs leg entry"
    (let [o (run/open-jar (mini-jar good-leg))]
      (is (= label (:label o)))
      (is (= #{:vs} (set (keys (:legs o)))))
      (is (= manifest-vs (get-in o [:manifest :caps :vs])))
      (is (= good-leg (get-in o [:legs :vs]))))))

(deftest mini-jar-runs-in-guest-under-caps-edn
  (testing "the miniature jar runs in-VS: grant = caps.edn :vs set, result and stdout as the leg computes"

    (let [inst (run/instantiate! (mini-jar good-leg) :vs {:clock {:frozen 41}})]
      (is (= manifest-vs (:grant inst)))
      (is (= #{"wasi:clocks/wall-clock" "wasi:cli/stdout"} (:need inst)))
      (is (= :vs-interp-standin (:engine inst)))
      (is (some? (:wall-clock (:roots inst))))
      (is (some? (:stdout (:roots inst))))
      (is (nil? (:network (:roots inst))))
      (is (nil? (:http-client (:roots inst))))
      (let [r (run/run-leg! inst "run")]
        (is (= [42] (:results r)))
        (is (= "42" (:stdout r)))
        (is (= label (:label r)))))
    (testing "run-jar! end to end, a second clock value"
      (is (= [8] (:results (run/run-jar! (mini-jar good-leg) :vs "run" {:clock {:frozen 7}}))))))
  (roots/bind-roots! nil))

(deftest capability-outside-caps-edn-refused-by-name
  (testing "wasi:sockets/tcp is not in mini.core's caps.edn"
    (is (not (contains? manifest-vs "wasi:sockets/tcp"))))
  (testing "a leg importing it is refused at instantiation, by check-world!, naming wasi:sockets/tcp"
    (roots/bind-roots! nil)
    (let [e (thrown (fn [] (run/instantiate! (mini-jar sockets-leg) :vs {})))
          d (ex-data e)]
      (is (some? e))
      (is (= :invs-runner/refused (:type d)))
      (is (= :check-world! (:via d)))
      (is (= "wasi:sockets/tcp" (:capability d)))
      (is (= "missing-grant" (:code d)))
      (is (= #{"wasi:sockets/tcp"} (set (:outside d))))
      (is (has-sub (ex-message e) "wasi:sockets/tcp"))
      (is (has-sub (ex-message e) "program requires :net"))
      (is (has-sub (ex-message e) "not in META-INF/vs/caps.edn grant"))
      (is (has-sub (ex-message e) label))
      (testing "a refused instantiation binds no roots"
        (is (nil? cap/*roots*))))))

(deftest requested-capability-outside-caps-edn-refused-by-name
  (testing "an instantiation attempt asking for wasi:http/outgoing-handler is refused by name"
    (let [e (thrown (fn [] (run/instantiate! (mini-jar good-leg) :vs {:request #{"wasi:http/outgoing-handler"}})))
          d (ex-data e)]
      (is (= :invs-runner/refused (:type d)))
      (is (= "wasi:http/outgoing-handler" (:capability d)))
      (is (has-sub (ex-message e) "wasi:http/outgoing-handler"))))
  (testing "a capability no Roots field carries is refused by the manifest gate, by name"
    (let [e (thrown (fn [] (run/instantiate! (mini-jar good-leg) :vs {:request #{"wasi:keyvalue/store"}})))
          d (ex-data e)]
      (is (= :invs-runner/refused (:type d)))
      (is (= :manifest (:via d)))
      (is (= "wasi:keyvalue/store" (:capability d)))
      (is (has-sub (ex-message e) "wasi:keyvalue/store")))))

(deftest local-policy-narrows-the-manifest
  (testing "manifest ∩ local policy: a policy without wall-clock refuses the leg, naming it"
    (let [e (thrown (fn [] (run/instantiate! (mini-jar good-leg) :vs
                                             {:policy (disj manifest-vs "wasi:clocks/wall-clock")})))
          d (ex-data e)]
      (is (= :invs-runner/refused (:type d)))
      (is (= "wasi:clocks/wall-clock" (:capability d))))))

(deftest a-leg-the-manifest-does-not-name
  (testing "asking for the :lpy leg of the :vs-only mini.core jar is refused"
    (let [e (thrown (fn [] (run/instantiate! (mini-jar good-leg) :lpy {})))]
      (is (= :invs-runner/no-leg (:type (ex-data e)))))))

(deftest standin-refuses-unsupported-opcode-by-name
  (let [inst (run/instantiate! (mini-jar i64-leg) :vs {})
        e (thrown (fn [] (run/run-leg! inst "run")))]
    (is (= :invs-runner/unsupported-op (:type (ex-data e))))
    (is (= 66 (:opcode (ex-data e)))))
  (roots/bind-roots! nil))
