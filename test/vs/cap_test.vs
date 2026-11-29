(ns cap-test
  "Phase 1 defprotocols in vs.cap (wasi-capability-mapping IMPL-PLAN §1.2–§1.3).
   Protocol and :capability names come only from the frozen vs.cap/capabilities
   registry at src/vs/cap.vs (W0-B, blob 2d4d395dc9f7e9772a50dccbd68b1159a4c36d41
   on integration ae99ee3df7abb990b1cdf1fd6916c63868a435cf). The form's own tests
   plus the existing cap-registry-test."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]))

(def expected-protocol-keys
  "Every defprotocol in vs.cap, in definition order."
  [:IInputStream :IOutputStream :IPollable :IByteSource
   :IWallClock :IMonotonicClock
   :ISecureRandom :IInsecureRandom :IInsecureSeed
   :IDescriptor :IReadableDescriptor :IWritableDescriptor :IDescriptorStreams :IPreopens
   :INetwork :IInstanceNetwork :ITcpSocket :ITcpListener :IUdpSocket :INameLookup
   :IEnvironment :IExit :ITerminal
   :IHttpRequest :IHttpResponse :IHttpFields :IHttpClient :IHttpHandler
   :IKvStore])

(def data-conventions
  "Named in the plan as data conventions, not dispatch protocols."
  [:IIoError :IHttpTypes])

(deftest protocol-index-complete
  (testing "the protocols table has exactly the defprotocol set"
    (is (= (set expected-protocol-keys) (set (keys cap/protocols))))
    (is (= 29 (count cap/protocols)))))

(deftest every-capability-is-in-the-registry
  (testing "every protocol :capability is a key of the frozen registry"
    (doseq [[pname d] cap/protocols]
      (is (contains? d :capability) (str pname " carries no :capability"))
      (is (contains? cap/capabilities (:capability d))
          (str pname " :capability " (:capability d) " is not in vs.cap/capabilities"))))
  (testing "ITerminal's five WIT names are all registry keys"
    (doseq [n (:terminal-interfaces (:ITerminal cap/protocols))]
      (is (contains? cap/capabilities n) (str "ITerminal names unknown interface " n)))))

(deftest no-invented-capability-names
  (testing "no protocol uses a capability string outside the frozen registry"
    (let [used (set (map :capability (vals cap/protocols)))]
      (doseq [n used]
        (is (contains? cap/capabilities n) (str "invented capability " n)))
      (is (not (contains? used "wasi-sql"))
          "ISql / wasi-sql is not in the frozen registry and must not appear"))))

(deftest data-conventions-are-not-protocols
  (testing "IIoError and IHttpTypes are data conventions, not dispatch protocols"
    (doseq [k data-conventions]
      (is (not (contains? cap/protocols k)) (str k " must not be a dispatch protocol"))))
  (testing "ISql is omitted because wasi-sql is not in the frozen registry"
    (is (not (contains? cap/protocols :ISql)))))

(deftest method-names-are-unique
  (testing "no two protocols in vs.cap share a callable method name"
    (let [seen (atom {})]
      (doseq [[pname d] cap/protocols
              m (keys (:methods d))]
        (is (not (contains? @seen m))
            (str "method " m " on " pname " collides with " (get @seen m)))
        (swap! seen assoc m pname)))))

(deftest method-vars-exist
  (testing "every indexed method is a function in vs.cap"
    (doseq [[pname d] cap/protocols
            m (keys (:methods d))
            :let [v (ns-resolve 'vs.cap (symbol (name m)))]]
      (is (some? v) (str pname " method " m " did not resolve"))
      (is (fn? (deref v)) (str pname " method " m " is not a fn in vs.cap"))))
  (testing "every protocol var resolves"
    (doseq [k expected-protocol-keys
            :let [v (ns-resolve 'vs.cap (symbol (name k)))]]
      (is (some? v) (str "missing protocol var vs.cap/" (name k))))))

(deftest facet-methods-are-on-the-union
  (testing "each facet-method is a method of the facet-of union protocol"
    (doseq [[pname d] cap/protocols
            :when (:facet d)
            m (:facet-methods d)]
      (is (contains? (:methods (get cap/protocols (:facet-of d))) m)
          (str pname " facet-method " m " is not on " (:facet-of d)))))
  (testing "each facet has a witness method of its own"
    (doseq [[pname d] cap/protocols
            :when (:facet d)]
      (is (contains? (:methods d) (:witness d))
          (str pname " witness " (:witness d) " is not in its :methods")))))

(deftest wasi-version-pin
  (testing "the §5.2 pin lives on vs.cap/wasi-version"
    (is (= "0.2.6" cap/wasi-version))))

(defrecord StubClock [t]
  cap/IWallClock
  (now [_] t)
  (resolution [_] 1))

(defrecord StubDir [name]
  cap/IDescriptor
  (open-at [_ path opts] (str name "/" path))
  (stat-at [_ path] {:path path})
  (read-dir [_] [name])
  (create-dir-at [_ path] path)
  (unlink-at [_ path] path)
  (rename-at [_ path to-d to] [path to])
  (sync [_] name)
  (readlink-at [_ path] path)
  (set-size-at [_ path size] size)
  (set-times-at [_ path times] times)
  (read-via-stream [_ path] path)
  (write-via-stream [_ path] path)
  cap/IReadableDescriptor
  (readable-descriptor [d] d)
  cap/IDescriptorStreams
  (descriptor-streams [d] d))

(deftest wall-clock-dispatch
  (testing "a stub IWallClock answers now and resolution"
    (let [c (->StubClock 42)]
      (is (true? (satisfies? cap/IWallClock c)))
      (is (= 42 (cap/now c)))
      (is (= 1 (cap/resolution c)))
      (is (false? (satisfies? cap/IMonotonicClock c))))))

(deftest descriptor-dispatch
  (testing "a stub directory implements the union and the read + streams facets"
    (let [d (->StubDir "root")]
      (is (true? (satisfies? cap/IDescriptor d)))
      (is (true? (satisfies? cap/IReadableDescriptor d)))
      (is (true? (satisfies? cap/IDescriptorStreams d)))
      (is (false? (satisfies? cap/IWritableDescriptor d)))
      (is (= "root/a" (cap/open-at d "a" {})))
      (is (= {:path "b"} (cap/stat-at d "b")))
      (is (= ["root"] (cap/read-dir d)))
      (is (= "root" (cap/sync d)))
      (is (= d (cap/readable-descriptor d)))
      (is (= d (cap/descriptor-streams d))))))

(deftest http-handler-dispatch
  (testing "IHttpHandler has the one method handle"
    (let [h (reify cap/IHttpHandler (handle [_ request] {:echo request}))]
      (is (true? (satisfies? cap/IHttpHandler h)))
      (is (= {:echo :req} (cap/handle h :req))))))
