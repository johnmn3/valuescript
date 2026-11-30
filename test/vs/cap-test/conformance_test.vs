(ns cap-test-conformance
  "Phase 1 T1: per-protocol conformance against both carrier families
   where the venue supports both (IMPL-PLAN section 11, vs.cap-test
   pattern). Family-only protocols are tested on the family that
   implements them. IHttpHandler is not minted in Phase 1 (incoming
   handler is a host role, not a root carrier)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.wasi]
            [vs.host.frame]))

(defn- mint
  ([ns-sym fn-sym]
   ((deref (ns-resolve ns-sym fn-sym))))
  ([ns-sym fn-sym handle]
   ((deref (ns-resolve ns-sym fn-sym)) handle)))

(defn- carries?
  "carries? on a cross-ns deftype is false here (the impl is in the
   protocol table under :vs-type, but carries? does not see it). Check
   the table directly."
  [proto x]
  (let [typ (:vs-type x)]
    (boolean (some (fn [t] (and (map? t) (contains? t typ)))
                   (vals (deref proto))))))

(def wasi 'vs.host.wasi)
(def frame 'vs.host.frame)
(def both [["wasi" wasi] ["frame" frame]])

(deftest i-wall-clock
  (testing "WASI WallClock"
    (let [c (mint wasi 'mint-wall-clock {:now 1000 :resolution 1})]
      (is (true? (carries? cap/IWallClock c)))
      (is (= 1000 (cap/now c)))
      (is (= 1 (cap/resolution c)))))
  (testing "frame TimerClock (wall)"
    (let [c (mint frame 'mint-timer-clock {:wall 10 :mono 20 :resolution 2})]
      (is (true? (carries? cap/IWallClock c)))
      (is (= 10 (cap/now c)))
      (is (= 2 (cap/resolution c))))))

(deftest i-monotonic-clock
  (testing "WASI MonoClock"
    (let [c (mint wasi 'mint-mono-clock {:now 2000 :resolution 1})]
      (is (true? (carries? cap/IMonotonicClock c)))
      (is (= 2000 (cap/monotonic-now c)))
      (is (= 1 (cap/monotonic-resolution c)))))
  (testing "frame TimerClock (monotonic)"
    (let [c (mint frame 'mint-timer-clock {:wall 10 :mono 20 :resolution 2})]
      (is (true? (carries? cap/IMonotonicClock c)))
      (is (= 20 (cap/monotonic-now c)))
      (is (= 2 (cap/monotonic-resolution c))))))

(deftest i-descriptor
  (doseq [[label ns-sym] both]
    (testing (str label " directory carrier")
      (let [d (mint ns-sym 'mint-root-dir)]
        (is (true? (carries? cap/IDescriptor d)))
        (cap/create-dir-at d "sub")
        (is (= ["sub"] (cap/read-dir d)))
        (let [child (cap/open-at d "sub" {:allow-dir true})
              out (cap/write-via-stream child "a.txt")]
          (cap/write out "hello")
          (cap/flush out)
          (is (= {:type :file :size 5 :path "a.txt"} (cap/stat-at child "a.txt")))
          (is (= "hello" (cap/read (cap/read-via-stream child "a.txt") 10)))
          (is (= ["b.txt"]
                 (do (cap/rename-at child "a.txt" child "b.txt")
                     (cap/read-dir child))))
          (is (= :ok (cap/sync child))))))))

(deftest i-readable-descriptor
  (doseq [[label ns-sym] both]
    (testing label
      (let [d (mint ns-sym 'mint-root-dir)]
        (is (true? (carries? cap/IReadableDescriptor d)))
        (is (= d (cap/readable-descriptor d)))))))

(deftest i-writable-descriptor
  (doseq [[label ns-sym] both]
    (testing label
      (let [d (mint ns-sym 'mint-root-dir)]
        (is (true? (carries? cap/IWritableDescriptor d)))
        (is (some? (cap/writable-descriptor d)))))))

(deftest i-descriptor-streams
  (doseq [[label ns-sym] both]
    (testing label
      (let [d (mint ns-sym 'mint-root-dir)]
        (is (true? (carries? cap/IDescriptorStreams d)))
        (is (= d (cap/descriptor-streams d)))))))

(deftest i-input-stream
  (testing "WASI StreamIn"
    (let [in (mint wasi 'mint-stream-in {:buf (atom "abcdef")})]
      (is (true? (carries? cap/IInputStream in)))
      (is (= "abc" (cap/read in 3)))
      (is (= 2 (cap/skip in 2)))
      (is (= "f" (cap/blocking-read in 10)))))
  (testing "frame FrameStreamIn"
    (let [in (mint frame 'mint-stream-in {:buf (atom "zz")})]
      (is (true? (carries? cap/IInputStream in)))
      (is (= "zz" (cap/read in 8))))))

(deftest i-output-stream
  (testing "WASI StreamOut + splice"
    (let [out (mint wasi 'mint-stream-out {:buf (atom "")})]
      (is (true? (carries? cap/IOutputStream out)))
      (is (= 2 (cap/write out "hi")))
      (is (= "hi" @(:buf (.-handle out))))
      (let [src (mint wasi 'mint-stream-in {:buf (atom "xyz")})
            dst (mint wasi 'mint-stream-out {:buf (atom "")})]
        (is (= 3 (cap/splice dst src 10)))
        (is (= "xyz" @(:buf (.-handle dst)))))))
  (testing "frame FrameStreamOut"
    (let [out (mint frame 'mint-stream-out {:buf (atom "")})]
      (is (true? (carries? cap/IOutputStream out)))
      (cap/blocking-write-and-flush out "ok")
      (is (= "ok" @(:buf (.-handle out)))))))

(deftest i-byte-source
  (doseq [[label ns-sym] both]
    (testing label
      (let [in (mint ns-sym 'mint-stream-in {:buf (atom "hello")})]
        (is (true? (carries? cap/IByteSource in)))
        (is (= "hello" (cap/read-bytes in 10)))))))

(deftest i-secure-random
  (testing "WASI SecureRandom"
    (let [r (mint wasi 'mint-secure-random {:counter (atom 0)})]
      (is (true? (carries? cap/ISecureRandom r)))
      (is (= [1 2 3] (cap/get-random-bytes r 3)))
      (is (number? (cap/get-random-u64 r)))))
  (testing "frame FrameRandom"
    (let [r (mint frame 'mint-frame-random {:counter (atom 9)})]
      (is (true? (carries? cap/ISecureRandom r)))
      (is (= 2 (count (cap/get-random-bytes r 2)))))))

(deftest i-insecure-random
  (testing "WASI only — frame has no IInsecureRandom carrier"
    (let [i (mint wasi 'mint-insecure-random {:bytes (atom 0)})]
      (is (true? (carries? cap/IInsecureRandom i)))
      (is (= [1 2] (cap/get-insecure-random-bytes i 2)))
      (is (number? (cap/get-insecure-random-u64 i))))))

(deftest i-insecure-seed
  (testing "WASI only — frame has no IInsecureSeed carrier"
    (let [s (mint wasi 'mint-seed {:seed [1 2]})]
      (is (true? (carries? cap/IInsecureSeed s)))
      (is (= [1 2] (cap/insecure-seed s))))))

(deftest i-network
  (doseq [[label ns-sym mint-fn] [["wasi" wasi 'mint-network] ["frame" frame 'mint-net]]]
    (testing label
      (let [n (mint ns-sym mint-fn {:dns {"ex" [{:addr "10.0.0.1"}]}})]
        (is (true? (carries? cap/INetwork n)))
        (is (true? (carries? cap/ITcpSocket (cap/tcp-create n :ipv4))))
        (is (true? (carries? cap/IUdpSocket (cap/udp-create n :ipv4))))))))

(deftest i-instance-network
  (doseq [[label ns-sym mint-fn] [["wasi" wasi 'mint-network] ["frame" frame 'mint-net]]]
    (testing label
      (let [n (mint ns-sym mint-fn {:dns {}})]
        (is (true? (carries? cap/IInstanceNetwork n)))
        (is (= n (cap/instance-network n)))))))

(deftest i-name-lookup
  (testing "WASI Network resolves names"
    (let [n (mint wasi 'mint-network {:dns {"ex" [{:addr "10.0.0.1"}]}})]
      (is (true? (carries? cap/INameLookup n)))
      (is (= n (cap/name-lookup n)))
      (is (= [{:addr "10.0.0.1"}] (cap/resolve n "ex")))))
  (testing "frame Net carries INameLookup"
    (let [n (mint frame 'mint-net {:dns {}})]
      (is (true? (carries? cap/INameLookup n)))
      (is (= n (cap/name-lookup n))))))

(deftest i-tcp-socket
  (testing "WASI TcpSocket"
    (let [n (mint wasi 'mint-network {:dns {}})
          tcp (cap/tcp-create n :ipv4)]
      (is (true? (carries? cap/ITcpSocket tcp)))
      (is (= "ex-host" (cap/tcp-start-connect tcp n "ex-host")))
      (is (= :ok (cap/tcp-finish-connect tcp)))
      (is (= :both (cap/tcp-shutdown tcp :both)))))
  (testing "frame FrameTcp"
    (let [n (mint frame 'mint-net {:dns {}})
          tcp (cap/tcp-create n :ipv4)]
      (is (true? (carries? cap/ITcpSocket tcp)))
      (is (= :ok (cap/tcp-start-listen tcp)))
      (is (true? (carries? cap/ITcpSocket (cap/tcp-accept tcp))))
      (is (= :both (cap/tcp-shutdown tcp :both))))))

(deftest i-tcp-listener
  (doseq [[label ns-sym mint-fn] [["wasi" wasi 'mint-network] ["frame" frame 'mint-net]]]
    (testing label
      (let [tcp (cap/tcp-create (mint ns-sym mint-fn {:dns {}}) :ipv4)]
        (is (true? (carries? cap/ITcpListener tcp)))))))

(deftest i-udp-socket
  (testing "WASI UdpSocket"
    (let [n (mint wasi 'mint-network {:dns {}})
          udp (cap/udp-create n :ipv4)]
      (is (true? (carries? cap/IUdpSocket udp)))
      (is (= "u" (cap/udp-start-bind udp n "u")))
      (is (= :ok (cap/udp-finish-bind udp)))
      (is (= 2 (cap/udp-send udp "hi")))))
  (testing "frame FrameUdp"
    (let [udp (cap/udp-create (mint frame 'mint-net {:dns {}}) :ipv4)]
      (is (true? (carries? cap/IUdpSocket udp))))))

(deftest i-environment
  (testing "WASI only — frame has no IEnvironment carrier"
    (let [e (mint wasi 'mint-environment {:env {"A" "1"} :args ["p"] :cwd "/tmp"})]
      (is (true? (carries? cap/IEnvironment e)))
      (is (= {"A" "1"} (cap/get-environment e)))
      (is (= ["p"] (cap/get-arguments e)))
      (is (= "/tmp" (cap/initial-cwd e))))))

(deftest i-exit
  (testing "WASI only — frame has no IExit carrier"
    (let [x (mint wasi 'mint-exit {:code (atom nil)})]
      (is (true? (carries? cap/IExit x)))
      (is (= 7 (cap/exit x 7))))))

(deftest i-terminal
  (testing "WASI only — frame has no ITerminal carrier"
    (let [t (mint wasi 'mint-terminal {:kind :stdout})]
      (is (true? (carries? cap/ITerminal t)))
      (is (= :stdout (cap/terminal-kind t))))))

(deftest i-http-request
  (doseq [[label ns-sym] both]
    (testing label
      (let [req (mint ns-sym 'mint-http-request {:method "GET" :path "/x"})]
        (is (true? (carries? cap/IHttpRequest req)))
        (is (= "GET" (cap/request-method req)))))))

(deftest i-http-response
  (doseq [[label ns-sym] both]
    (testing label
      (let [c (mint ns-sym 'mint-http-client {})
            req (mint ns-sym 'mint-http-request {:method "GET" :path "/x"})
            resp (cap/send-request c req)]
        (is (true? (carries? cap/IHttpResponse resp)))
        (is (= 200 (cap/response-status resp)))
        (is (= "echo:/x" (cap/response-body resp)))))))

(deftest i-http-client
  (doseq [[label ns-sym] both]
    (testing label
      (let [c (mint ns-sym 'mint-http-client {})]
        (is (true? (carries? cap/IHttpClient c)))
        (is (true? (carries? cap/IHttpResponse
                            (cap/send-request c (mint ns-sym 'mint-http-request {:method "GET" :path "/x"})))))))))

(deftest i-http-fields
  (testing "WASI only — frame has no IHttpFields carrier"
    (let [f (mint wasi 'mint-http-fields {:fields (atom {})})]
      (is (true? (carries? cap/IHttpFields f)))
      (cap/fields-set f "h" ["v"])
      (is (= ["v"] (cap/fields-get f "h")))
      (is (= [["h" ["v"]]] (cap/fields-entries f))))))

(deftest i-kv-store
  (testing "frame only — WASI has no IKvStore carrier"
    (let [s (mint frame 'mint-kv-store {:store (atom {})})]
      (is (true? (carries? cap/IKvStore s)))
      (is (false? (cap/kv-exists s "k")))
      (cap/kv-set s "k" 3)
      (is (true? (cap/kv-exists s "k")))
      (is (= 3 (cap/kv-get s "k")))
      (cap/kv-delete s "k")
      (is (nil? (cap/kv-get s "k"))))))

(deftest i-pollable
  (testing "WASI only — frame has no IPollable carrier"
    (let [p (mint wasi 'mint-pollable {:ready (atom false)})]
      (is (true? (carries? cap/IPollable p)))
      (is (false? (cap/ready p)))
      (is (true? (cap/block-pollable p)))
      (is (true? (cap/ready p))))))

(deftest i-preopens
  (testing "WASI only — frame has no IPreopens carrier"
    (let [d (mint wasi 'mint-root-dir)
          pre (mint wasi 'mint-preopens {:dirs [["/" d]]})]
      (is (true? (carries? cap/IPreopens pre)))
      (is (= [["/" d]] (cap/get-directories pre))))))
