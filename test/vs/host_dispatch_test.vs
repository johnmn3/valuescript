(ns host-dispatch-test
;; vs-test-timeout: 180
  "Wave 6 PREP — dispatch from the vs.host carriers (frame and WASI)
   to the host implementations. A test for each carrier, plus the
   unknown-op fixture (fails loudly)."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.cap :as cap]
            [vs.host.dispatch :as d]))

(defn- thrown-ex [f]
  (try (f) :no-throw (catch :default e e)))

(defn- thrown-data [f]
  (let [e (thrown-ex f)]
    (if (= e :no-throw) :no-throw (ex-data e))))

(defn- thrown-msg [f]
  (let [e (thrown-ex f)]
    (if (= e :no-throw) :no-throw (str e))))

(defn- load-fixture []
  (let [paths ["test/vs/fixtures/host-dispatch/unknown-op.edn"
               "vs/fixtures/host-dispatch/unknown-op.edn"]
        s (loop [ps paths]
            (if (empty? ps)
              nil
              (let [t (try (slurp (first ps)) (catch :default _ nil))]
                (if t t (recur (rest ps))))))]
    (when (nil? s)
      (throw (ex-info "unknown-op fixture not found" {:paths paths})))
    (read-string s)))

(defn- backend
  ([served] (backend served {}))
  ([served impl] (d/test-backend {:served served :impl impl})))

;; ── table + dispatch! ───────────────────────────────────────────────

(deftest family-carriers-match-plan
  (testing "§8.1 families are present"
    (doseq [fam [:net :http :fetch :kv :timer :opfs :idb :random]]
      (is (map? (get d/family-carriers fam)) (str "missing family " fam))))
  (testing "each frame/wasi constructor named in the table is a fn"
    (is (fn? d/frame-net))
    (is (fn? d/wasi-network))
    (is (fn? d/frame-http-handler))
    (is (fn? d/frame-http-client))
    (is (fn? d/wasi-http-client))
    (is (fn? d/frame-kv))
    (is (fn? d/frame-timer))
    (is (fn? d/wasi-wall-clock))
    (is (fn? d/wasi-mono-clock))
    (is (fn? d/frame-fs))
    (is (fn? d/wasi-dir))
    (is (fn? d/frame-idb))
    (is (fn? d/frame-random))
    (is (fn? d/wasi-random))))

(deftest known-op-table
  (is (true? (d/known-op? :timer :wait)))
  (is (true? (d/known-op? :fetch :send)))
  (is (false? (d/known-op? :timer :not-a-verb)))
  (is (false? (d/known-op? :not-a-family :anything))))

(deftest dispatch-records-and-returns
  (let [b (backend #{:kv} {[:kv :get] (fn [args] (str "v:" (first args)))})
        v (d/dispatch! b :kv :get ["alpha"])]
    (is (= "v:alpha" v))
    (is (= [[:kv :get ["alpha"]]] @(:log b)))))

;; ── unknown / unserved fixture ──────────────────────────────────────

(deftest unknown-host-op-fails-loudly
  (testing "checked-in fixture: every entry fails loudly"
    (let [rows (load-fixture)]
      (is (sequential? rows))
      (is (pos? (count rows)))
      (doseq [row rows]
        (let [fam (:family row)
              verb (:verb row)
              reason (:reason row)
              served (or (:served row) #{})
              b (backend served)
              e (thrown-ex (fn [] (d/dispatch! b fam verb [])))
              data (if (= e :no-throw) nil (ex-data e))
              msg (if (= e :no-throw) "" (str e))]
          (is (not= e :no-throw) (str "should have thrown " fam "/" verb))
          (is (string? msg))
          (cond
            (= reason :unknown-op)
            (do (is (= "unknown-op" (:code data)) (str "code " fam "/" verb))
                (is (= fam (:family data)))
                (is (= verb (:verb data)))
                (is (str/includes? msg "unknown host op")))
            (= reason :unserved)
            (do (is (= "unserved-family" (:code data)) (str "code " fam "/" verb))
                (is (= fam (:family data)))
                (is (str/includes? msg "no host serves op family")
                    (str "msg=" msg)))
            :else (is false (str "bad reason " reason))))))))

(deftest unknown-op-through-carrier-fails-loudly
  (testing "a frame timer on a backend that does not serve :timer fails loudly"
    (let [c (d/frame-timer (backend #{:random}))
          msg (thrown-msg (fn [] (cap/now c)))]
      (is (string? msg))
      (is (str/includes? msg "no host serves op family :timer"))))
  (testing "a WASI http client on a backend that does not serve :fetch fails loudly"
    (let [c (d/wasi-http-client (backend #{:timer}))
          req (d/http-request {:path "/x"})
          msg (thrown-msg (fn [] (cap/send-request c req)))]
      (is (string? msg))
      (is (str/includes? msg "no host serves op family :fetch"))))
  (testing "live-backend under vs test (no VS_HOST_OPS) fails loudly"
    (let [msg (thrown-msg (fn [] (d/dispatch! (d/live-backend) :timer :wait [1])))]
      (is (string? msg))
      (is (str/includes? msg "no host serves op family :timer")))))

;; ── frame carriers (a test for each) ────────────────────────────────

(deftest frame-timer-carrier
  (let [b (backend #{:timer}
                  {[:timer :now] (fn [_] 1000)
                   [:timer :resolution] (fn [_] 1)
                   [:timer :mono-now] (fn [_] 2000)
                   [:timer :mono-resolution] (fn [_] 2)})
        c (d/frame-timer b)]
    (is (= 1000 (cap/now c)))
    (is (= 1 (cap/resolution c)))
    (is (= 2000 (cap/monotonic-now c)))
    (is (= 2 (cap/monotonic-resolution c)))
    (is (= 4 (count @(:log b))))
    (is (= :timer (first (first @(:log b)))))))

(deftest frame-random-carrier
  (let [b (backend #{:random}
                  {[:random :bytes] (fn [args] (vec (repeat (first args) 7)))
                   [:random :u64] (fn [_] 99)})
        c (d/frame-random b)]
    (is (= [7 7 7] (cap/get-random-bytes c 3)))
    (is (= 99 (cap/get-random-u64 c)))
    (is (= [[:random :bytes [3]] [:random :u64 []]] @(:log b)))))

(deftest frame-kv-carrier
  (let [store (atom {})
        b (backend #{:kv}
                  {[:kv :put] (fn [args]
                                (swap! store assoc (first args) (nth args 1))
                                nil)
                   [:kv :get] (fn [args] (get @store (first args)))
                   [:kv :delete] (fn [args] (swap! store dissoc (first args)) nil)
                   [:kv :exists] (fn [args] (contains? @store (first args)))})
        c (d/frame-kv b)]
    (cap/kv-set c "k" "v")
    (is (= "v" (cap/kv-get c "k")))
    (is (true? (cap/kv-exists c "k")))
    (cap/kv-delete c "k")
    (is (nil? (cap/kv-get c "k")))
    (is (false? (cap/kv-exists c "k")))
    (is (pos? (count @(:log b))))))

(deftest frame-http-client-carrier
  (let [b (backend #{:fetch}
                  {[:fetch :send] (fn [args] {:status 200 :body (str "ok:" (first args))})})
        c (d/frame-http-client b)
        req (d/http-request {:path "/mini"})
        resp (cap/send-request c req)]
    (is (= 200 (cap/response-status resp)))
    (is (= "ok:/mini" (cap/response-body resp)))
    (is (= [[:fetch :send ["/mini" {:method "GET" :headers {} :body nil}]]] @(:log b)))))

(deftest frame-http-client-sends-method-headers-and-body
  (testing "W5: the request's method, headers and body reach the fetch op, not its path alone"
    (let [b (backend #{:fetch} {[:fetch :send] (fn [args] {:status 201 :body (get (second args) :body)})})
          c (d/frame-http-client b)
          req (d/http-request {:method "PUT" :path "http://x.test/k" :headers {"content-type" "text/plain"} :body "v1"})
          resp (cap/send-request c req)]
      (is (= 201 (cap/response-status resp)))
      (is (= "v1" (cap/response-body resp)))
      (is (= [[:fetch :send ["http://x.test/k" {:method "PUT" :headers {"content-type" "text/plain"} :body "v1"}]]]
             @(:log b))))))

(deftest frame-net-carrier
  (testing "W4: no net op creates an unconnected socket or resolves a name — refused not-served, nothing dispatched"
    (let [b (backend #{:net})
          c (d/frame-net b)]
      (is (= "not-served" (:code (thrown-data (fn [] (cap/tcp-create c :ipv4))))))
      (is (= "not-served" (:code (thrown-data (fn [] (cap/udp-create c :ipv4))))))
      (is (= "not-served" (:code (thrown-data (fn [] (cap/resolve c "example.test"))))))
      (is (= c (cap/instance-network c)))
      (is (= [] @(:log b))))))

(deftest frame-fs-carrier
  (let [files (atom ["a.txt" "b.txt"])
        b (backend #{:opfs}
                  {[:opfs :list] (fn [_] @files)
                   [:opfs :delete] (fn [args]
                                     (swap! files (fn [xs] (vec (remove (fn [x] (= x (first args))) xs))))
                                     nil)
                   [:opfs :read] (fn [args] (str "body:" (first args)))
                   [:opfs :write] (fn [args] nil)})
        c (d/frame-fs b)]
    (is (= ["a.txt" "b.txt"] (cap/read-dir c)))
    (is (= "body:a.txt" (cap/read-via-stream c "a.txt")))
    (cap/unlink-at c "a.txt")
    (is (= ["b.txt"] (cap/read-dir c)))
    (is (= c (cap/readable-descriptor c)))
    (is (pos? (count @(:log b))))
    (testing "W6: a descriptor method no opfs op serves refuses not-served — never a success that did nothing"
      (doseq [f [(fn [] (cap/stat-at c "b.txt")) (fn [] (cap/create-dir-at c "d")) (fn [] (cap/rename-at c "b.txt" c "c.txt"))
                 (fn [] (cap/sync c)) (fn [] (cap/readlink-at c "b.txt")) (fn [] (cap/set-size-at c "b.txt" 0))
                 (fn [] (cap/set-times-at c "b.txt" nil))]]
        (is (= "not-served" (:code (thrown-data f))))))))

(deftest frame-idb-carrier
  (let [b (backend #{:idb}
                  {[:idb :keys] (fn [args] [(str (first args) ":k1")])
                   [:idb :get] (fn [args] (str (first args) "/" (nth args 1)))
                   [:idb :delete] (fn [_] nil)
                   [:idb :put] (fn [_] nil)})
        c (d/frame-idb b "storeA")]
    (is (= ["storeA:k1"] (cap/read-dir c)))
    (is (= "storeA/item" (cap/read-via-stream c "item")))
    (cap/unlink-at c "item")
    (is (= :idb (first (first @(:log b)))))
    (is (= "not-served" (:code (thrown-data (fn [] (cap/create-dir-at c "d"))))))
    (is (= "not-served" (:code (thrown-data (fn [] (cap/sync c))))))))

(deftest frame-http-handler-carrier
  (testing "W4: a host hands the program its requests; no host op handles one for it — refused, nothing dispatched"
    (let [b (backend #{:http})
          c (d/frame-http-handler b)
          data (thrown-data (fn [] (cap/handle c (d/http-request {:path "/in"}))))]
      (is (= "not-served" (:code data)))
      (is (= [] @(:log b))))))

(deftest live-arms-for-every-listed-verb
  (testing "W4: the clocks' arms read the program's own WASI clocks (no host needed)"
    (let [inv (:invoke (d/live-backend))]
      (is (pos? (inv :timer :now [])))
      (is (= 1 (inv :timer :resolution [])))
      (is (number? (inv :timer :mono-now [])))
      (is (= 1 (inv :timer :mono-resolution [])))))
  (testing "W4: no listed pair falls through to unknown-op: each arm reaches vs.host, which (no host here) refuses not-served"
    (let [inv (:invoke (d/live-backend))]
      (doseq [[fam verbs] d/ops
              verb verbs
              :when (not (contains? #{[:timer :now] [:timer :resolution] [:timer :mono-now] [:timer :mono-resolution]
                                      [:http :respond] [:worker :post-parent] [:worker :close] [:worker :recv]
                                      [:worker :next]}
                                    [fam verb]))]
        (let [d (thrown-data (fn [] (inv fam verb (case fam
                                                    :kv ["k"] :sql ["SELECT 1"] :fetch ["http://x.test/"]
                                                    :net [1] :random [4] :timer [1] :opfs ["f"] :idb ["s" "k"]
                                                    :worker ["u" :host] :prove [{} {}] :proc [["true"]] :ws ["a" "b"]
                                                    []))))]
          (is (not= "unknown-op" (when (map? d) (:code d))) (str fam "/" verb " has no live arm")))))))

;; ── WASI carriers (a test for each) ─────────────────────────────────

(deftest wasi-wall-clock-carrier
  (let [b (backend #{:timer}
                  {[:timer :now] (fn [_] 42)
                   [:timer :resolution] (fn [_] 3)})
        c (d/wasi-wall-clock b)]
    (is (= 42 (cap/now c)))
    (is (= 3 (cap/resolution c)))
    (is (= [[:timer :now []] [:timer :resolution []]] @(:log b)))))

(deftest wasi-mono-clock-carrier
  (let [b (backend #{:timer}
                  {[:timer :mono-now] (fn [_] 7)
                   [:timer :mono-resolution] (fn [_] 9)})
        c (d/wasi-mono-clock b)]
    (is (= 7 (cap/monotonic-now c)))
    (is (= 9 (cap/monotonic-resolution c)))
    (is (= [[:timer :mono-now []] [:timer :mono-resolution []]] @(:log b)))))

(deftest wasi-random-carrier
  (let [b (backend #{:random}
                  {[:random :bytes] (fn [args] (vec (repeat (first args) 1)))
                   [:random :u64] (fn [_] 5)})
        c (d/wasi-random b)]
    (is (= [1 1] (cap/get-random-bytes c 2)))
    (is (= 5 (cap/get-random-u64 c)))
    (is (= :random (first (first @(:log b)))))))

(deftest wasi-network-carrier
  (let [b (backend #{:net})
        c (d/wasi-network b)]
    (is (= "not-served" (:code (thrown-data (fn [] (cap/tcp-create c :ipv6))))))
    (is (= "not-served" (:code (thrown-data (fn [] (cap/udp-create c :ipv6))))))
    (is (= "not-served" (:code (thrown-data (fn [] (cap/resolve c "wasi.test"))))))
    (is (= c (cap/instance-network c)))
    (is (= [] @(:log b)))))

(deftest wasi-http-client-carrier
  (let [b (backend #{:fetch}
                  {[:fetch :send] (fn [args] {:status 204 :body (str "wasi:" (first args))})})
        c (d/wasi-http-client b)
        resp (cap/send-request c (d/http-request {:path "/wasi"}))]
    (is (= 204 (cap/response-status resp)))
    (is (= "wasi:/wasi" (cap/response-body resp)))
    (is (= [[:fetch :send ["/wasi" {:method "GET" :headers {} :body nil}]]] @(:log b)))))

(deftest wasi-dir-carrier
  (let [b (backend #{:opfs}
                  {[:opfs :list] (fn [_] ["w.txt"])
                   [:opfs :read] (fn [args] (str "wasi-body:" (first args)))
                   [:opfs :delete] (fn [_] nil)
                   [:opfs :write] (fn [_] nil)})
        c (d/wasi-dir b)]
    (is (= ["w.txt"] (cap/read-dir c)))
    (is (= "wasi-body:w.txt" (cap/read-via-stream c "w.txt")))
    (cap/unlink-at c "w.txt")
    (is (= c (cap/writable-descriptor c)))
    (is (pos? (count @(:log b))))))
