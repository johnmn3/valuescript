(ns host-lower-carriers-test
  "Phase 1 F3/F4: Family B carriers lower to existing vs.host families
   through a stub backend (no live host under vs test). Family A
   handles can carry a preview1 :fd or component :resource, and open-at
   keeps them (the kernel arm path is not changed). Default mint stays
   in-memory, so existing suites are not re-routed."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.lower :as lower]
            [vs.host.frame]
            [vs.host.wasi]))

(defn- mint
  ([ns-sym fn-sym]
   ((deref (ns-resolve ns-sym fn-sym))))
  ([ns-sym fn-sym handle]
   ((deref (ns-resolve ns-sym fn-sym)) handle)))

(def frame 'vs.host.frame)
(def wasi 'vs.host.wasi)

(defn- stub-fs []
  (let [store (atom {})]
    {:backend :stub
     :segs []
     :family :fs
     :ops {:opfs-list (fn [] (vec (keys @store)))
           :opfs-read (fn [name] (get @store name))
           :opfs-write (fn [name v] (swap! store assoc name v) nil)
           :opfs-delete (fn [name] (swap! store dissoc name) nil)}
     :store store}))

(deftest frame-kv-lowers-to-kv-family
  (let [store (atom {})
        s (mint frame 'mint-kv-store
                {:backend :stub
                 :ops {:kv-get (fn [k] (get @store k))
                       :kv-put (fn [k v] (swap! store assoc k v) nil)
                       :kv-delete (fn [k] (swap! store dissoc k) nil)}})]
    (is (false? (cap/kv-exists s "k")))
    (cap/kv-set s "k" "3")
    (is (true? (cap/kv-exists s "k")))
    (is (= "3" (cap/kv-get s "k")))
    (cap/kv-delete s "k")
    (is (nil? (cap/kv-get s "k")))))

(deftest frame-random-lowers-to-random-family
  (let [r (mint frame 'mint-frame-random
                {:backend :stub
                 :ops {:random-hex (fn [n] (subs "0102030405060708" 0 (* 2 n)))}})]
    (is (= [1 2 3] (cap/get-random-bytes r 3)))))

(deftest frame-http-lowers-to-fetch-family
  (let [c (mint frame 'mint-http-client
                {:backend :stub
                 :ops {:fetch (fn [url init]
                                {:status 201 :body (str "host:" url ":" (:method init))})}})
        req (mint frame 'mint-http-request {:method "GET" :path "/z"})
        resp (cap/send-request c req)]
    (is (= 201 (cap/response-status resp)))
    (is (= "host:/z:GET" (cap/response-body resp)))))

(deftest frame-fs-lowers-to-opfs-family
  (let [h (stub-fs)
        d (mint frame 'mint-fs-dir h)]
    (is (= [] (cap/read-dir d)))
    (let [out (cap/write-via-stream d "a.txt")]
      (cap/write out "hello")
      (cap/flush out))
    (is (= ["a.txt"] (cap/read-dir d)))
    (is (= {:type :file :size 5 :path "a.txt"} (cap/stat-at d "a.txt")))
    (is (= "hello" (cap/read (cap/read-via-stream d "a.txt") 10)))
    (cap/unlink-at d "a.txt")
    (is (= [] (cap/read-dir d)))))

(deftest memory-mint-is-unchanged
  (testing "a default root dir does not lower; it is still in-memory"
    (let [d (mint frame 'mint-root-dir)]
      (is (false? (lower/lower-fs? (.-handle d))))
      (cap/create-dir-at d "sub")
      (is (= ["sub"] (cap/read-dir d))))))

(deftest wasi-fd-survives-open-at
  (testing "Family A handles may wrap a preview1 fd; open-at keeps it"
    (let [root (mint wasi 'mint-dir {:fd 3
                                    :tree (atom {:type :dir :entries {}})
                                    :segs []})]
      (is (= 3 (lower/preview1-fd (.-handle root))))
      (cap/create-dir-at root "sub")
      (let [child (cap/open-at root "sub" {:allow-dir true})]
        (is (= 3 (lower/preview1-fd (.-handle child))))))))
