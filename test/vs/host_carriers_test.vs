(ns host-carriers-test
  "Phase 1 vs.host WASI + frame carriers (IMPL-PLAN §2). Conformance
   against both families; error shape (IMPL-PLAN §1.4). Mints go through
   the private mint-* vars (constructors are not public)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.wasi]
            [vs.host.frame]))

(defn- mint
  "Call a private mint-* fn in vs.host.wasi or vs.host.frame."
  ([ns-sym fn-sym]
   ((deref (ns-resolve ns-sym fn-sym))))
  ([ns-sym fn-sym handle]
   ((deref (ns-resolve ns-sym fn-sym)) handle)))

(defn- thrown-data [f]
  (try (f) :no-throw (catch :default e (ex-data e))))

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

(deftest mints-are-private
  (testing "mint-* fns are not public vars"
    (doseq [ns-sym [wasi frame]
            n (map str (keys (ns-publics ns-sym)))]
      (is (not (re-find #"^mint-" n)) (str ns-sym " public mint: " n))))
  (testing "VS deftype emits public ->Type factories; programs must not call them (census will grep). Tests use only mint-*."
    (is (contains? (ns-publics wasi) '->DirDescriptor))
    (is (contains? (ns-publics frame) '->FsDir))))

(deftest both-families-clocks
  (testing "WASI WallClock + MonoClock"
    (let [w (mint wasi 'mint-wall-clock {:now 1000 :resolution 1})
          m (mint wasi 'mint-mono-clock {:now 2000 :resolution 1})]
      (is (true? (carries? cap/IWallClock w)))
      (is (true? (carries? cap/IMonotonicClock m)))
      (is (false? (carries? cap/IMonotonicClock w)))
      (is (= 1000 (cap/now w)))
      (is (= 1 (cap/resolution w)))
      (is (= 2000 (cap/monotonic-now m)))
      (is (= 1 (cap/monotonic-resolution m)))))
  (testing "frame TimerClock implements both clock protocols"
    (let [c (mint frame 'mint-timer-clock {:wall 10 :mono 20 :resolution 2})]
      (is (true? (carries? cap/IWallClock c)))
      (is (true? (carries? cap/IMonotonicClock c)))
      (is (= 10 (cap/now c)))
      (is (= 20 (cap/monotonic-now c)))
      (is (= 2 (cap/resolution c)))
      (is (= 2 (cap/monotonic-resolution c))))))

(deftest both-families-fs
  (doseq [[label ns-sym] [["wasi" wasi] ["frame" frame]]]
    (testing (str label " directory carrier implements all three facets")
      (let [d (mint ns-sym 'mint-root-dir)]
        (is (true? (carries? cap/IDescriptor d)))
        (is (true? (carries? cap/IReadableDescriptor d)))
        (is (true? (carries? cap/IWritableDescriptor d)))
        (is (true? (carries? cap/IDescriptorStreams d)))
        (is (= d (cap/readable-descriptor d)))
        (cap/create-dir-at d "sub")
        (is (= ["sub"] (cap/read-dir d)))
        (let [child (cap/open-at d "sub" {:allow-dir true})]
          (is (true? (carries? cap/IDescriptor child)))
          (let [out (cap/write-via-stream child "a.txt")]
            (is (true? (carries? cap/IOutputStream out)))
            (cap/write out "hello")
            (cap/flush out))
          (is (= {:type :file :size 5 :path "a.txt"} (cap/stat-at child "a.txt")))
          (let [in (cap/read-via-stream child "a.txt")]
            (is (true? (carries? cap/IInputStream in)))
            (is (true? (carries? cap/IByteSource in)))
            (is (= "hello" (cap/read in 10)))
            (is (= "hello" (cap/read-bytes (cap/read-via-stream child "a.txt") 10)))))
        (cap/unlink-at d "sub/a.txt")
        (let [data (thrown-data #(cap/stat-at d "sub/a.txt"))]
          (is (= "wasi:filesystem/types" (:capability data)))
          (is (= "wasi:filesystem/types" (:interface data)))
          (is (= "no-entry" (:code data))))))))

(deftest error-shape
  (testing "a missing path on both families uses the §1.4 ex-info shape"
    (doseq [ns-sym [wasi frame]]
      (let [d (mint ns-sym 'mint-root-dir)
            data (thrown-data #(cap/open-at d "nope" {}))]
        (is (map? data))
        (is (= "wasi:filesystem/types" (:capability data)))
        (is (= "wasi:filesystem/types" (:interface data)))
        (is (= "no-entry" (:code data)))))))

(deftest streams
  (testing "WASI StreamIn / StreamOut + splice"
    (let [in (mint wasi 'mint-stream-in {:buf (atom "abcdef")})
          out (mint wasi 'mint-stream-out {:buf (atom "")})]
      (is (= "abc" (cap/read in 3)))
      (is (= 2 (cap/skip in 2)))
      (is (= "f" (cap/blocking-read in 10)))
      (is (= 2 (cap/write out "hi")))
      (is (= "hi" @(:buf (.-handle out))))
      (let [src (mint wasi 'mint-stream-in {:buf (atom "xyz")})
            dst (mint wasi 'mint-stream-out {:buf (atom "")})]
        (is (= 3 (cap/splice dst src 10)))
        (is (= "xyz" @(:buf (.-handle dst)))))))
  (testing "frame streams"
    (let [in (mint frame 'mint-stream-in {:buf (atom "zz")})
          out (mint frame 'mint-stream-out {:buf (atom "")})]
      (is (= "zz" (cap/read-bytes in 8)))
      (cap/blocking-write-and-flush out "ok")
      (is (= "ok" @(:buf (.-handle out)))))))

(deftest random-and-seed
  (testing "WASI SecureRandom / InsecureRandom / Seed"
    (let [r (mint wasi 'mint-secure-random {:counter (atom 0)})
          i (mint wasi 'mint-insecure-random {:bytes (atom 0)})
          s (mint wasi 'mint-seed {:seed [1 2]})]
      (is (true? (carries? cap/ISecureRandom r)))
      (is (= [1 2 3] (cap/get-random-bytes r 3)))
      (is (number? (cap/get-random-u64 r)))
      (is (= [1 2] (cap/get-insecure-random-bytes i 2)))
      (is (= [1 2] (cap/insecure-seed s)))))
  (testing "frame FrameRandom"
    (let [r (mint frame 'mint-frame-random {:counter (atom 9)})]
      (is (true? (carries? cap/ISecureRandom r)))
      (is (= 2 (count (cap/get-random-bytes r 2)))))))

(deftest network-and-sockets
  (testing "WASI Network mints sockets and resolves names"
    (let [n (mint wasi 'mint-network {:dns {"ex" [{:addr "10.0.0.1"}]}})
          tcp (cap/tcp-create n :ipv4)
          udp (cap/udp-create n :ipv4)]
      (is (true? (carries? cap/INetwork n)))
      (is (true? (carries? cap/INameLookup n)))
      (is (= n (cap/name-lookup n)))
      (is (= n (cap/instance-network n)))
      (is (true? (carries? cap/ITcpSocket tcp)))
      (is (true? (carries? cap/ITcpListener tcp)))
      (is (true? (carries? cap/IUdpSocket udp)))
      (is (= "ex-host" (cap/tcp-start-connect tcp n "ex-host")))
      (is (= :ok (cap/tcp-finish-connect tcp)))
      (is (= "u" (cap/udp-start-bind udp n "u")))
      (is (= :ok (cap/udp-finish-bind udp)))
      (is (= [{:addr "10.0.0.1"}] (cap/resolve n "ex")))))
  (testing "frame Net"
    (let [n (mint frame 'mint-net {:dns {}})
          tcp (cap/tcp-create n :ipv4)]
      (is (true? (carries? cap/ITcpSocket tcp)))
      (is (= :ok (cap/tcp-start-listen tcp)))
      (is (true? (carries? cap/ITcpSocket (cap/tcp-accept tcp)))))))

(deftest environment-exit-terminal
  (let [e (mint wasi 'mint-environment {:env {"A" "1"} :args ["p"] :cwd "/tmp"})
        x (mint wasi 'mint-exit {:code (atom nil)})
        t (mint wasi 'mint-terminal {:kind :stdout})]
    (is (= {"A" "1"} (cap/get-environment e)))
    (is (= ["p"] (cap/get-arguments e)))
    (is (= "/tmp" (cap/initial-cwd e)))
    (is (= 7 (cap/exit x 7)))
    (is (= :stdout (cap/terminal-kind t)))))

(deftest http-both-families
  (doseq [[label ns-sym] [["wasi" wasi] ["frame" frame]]]
    (testing (str label " HttpClient")
      (let [c (mint ns-sym 'mint-http-client {})
            req (mint ns-sym 'mint-http-request {:method "GET" :path "/x"})]
        (is (true? (carries? cap/IHttpClient c)))
        (is (true? (carries? cap/IHttpRequest req)))
        (is (= "GET" (cap/request-method req)))
        (let [resp (cap/send-request c req)]
          (is (true? (carries? cap/IHttpResponse resp)))
          (is (= 200 (cap/response-status resp)))
          (is (= "echo:/x" (cap/response-body resp))))))))

(deftest kv-store-frame
  (let [s (mint frame 'mint-kv-store {:store (atom {})})]
    (is (false? (cap/kv-exists s "k")))
    (cap/kv-set s "k" 3)
    (is (true? (cap/kv-exists s "k")))
    (is (= 3 (cap/kv-get s "k")))
    (cap/kv-delete s "k")
    (is (nil? (cap/kv-get s "k")))))

(deftest pollable-and-preopens
  (let [p (mint wasi 'mint-pollable {:ready (atom false)})
        d (mint wasi 'mint-root-dir)
        pre (mint wasi 'mint-preopens {:dirs [["/" d]]})]
    (is (false? (cap/ready p)))
    (is (true? (cap/block-pollable p)))
    (is (true? (cap/ready p)))
    (is (= [["/" d]] (cap/get-directories pre)))))

(deftest http-fields
  (let [f (mint wasi 'mint-http-fields {:fields (atom {})})]
    (cap/fields-set f "h" ["v"])
    (is (= ["v"] (cap/fields-get f "h")))
    (is (= [["h" ["v"]]] (cap/fields-entries f)))))
