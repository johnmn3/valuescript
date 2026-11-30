(ns host-roots-test
  "Phase 1 Roots record, vs.cap/*roots* binding, and check-world!
   (IMPL-PLAN §2, §6.3, §8.2)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cap :as cap]
            [vs.host.roots :as roots]))

(defn- thrown-data [f]
  (try (f) :no-throw (catch :default e (ex-data e))))

(defn- thrown-msg [f]
  (try (f) :no-throw (catch :default e (ex-message e))))

(def sample-grant
  {:dirs {"/host/data" {:guest "/data" :perms :read}}
   :env {"APP" "1"}
   :args ["--serve"]
   :net {:tcp true :udp false :dns true}
   :http {:outgoing true}
   :stdio :inherit
   :clock :system
   :random :system})

(deftest roots-from-wasi-grant
  (let [r (roots/roots-from-grant sample-grant :wasi)]
    (is (some? (:preopens r)))
    (is (some? (:network r)))
    (is (some? (:env r)))
    (is (some? (:wall-clock r)))
    (is (some? (:mono-clock r)))
    (is (some? (:secure-random r)))
    (is (some? (:insecure-random r)))
    (is (some? (:insecure-seed r)))
    (is (some? (:stdin r)))
    (is (some? (:stdout r)))
    (is (some? (:stderr r)))
    (is (some? (:exit r)))
    (is (some? (:terminal r)))
    (is (some? (:http-client r)))
    (is (= {"APP" "1"} (cap/get-environment (:env r))))
    (is (= ["--serve"] (cap/get-arguments (:env r))))
    (is (= 0 (cap/now (:wall-clock r))))
    (is (number? (cap/monotonic-now (:mono-clock r))))))

(deftest roots-from-frame-grant
  (let [r (roots/roots-from-grant sample-grant :frame)]
    (is (some? (:preopens r)))
    (is (some? (:network r)))
    (is (some? (:wall-clock r)))
    (is (identical? (:wall-clock r) (:mono-clock r)))
    (is (some? (:secure-random r)))
    (is (nil? (:insecure-random r)))
    (is (some? (:stdin r)))
    (is (some? (:http-client r)))
    (is (= 0 (cap/now (:wall-clock r))))
    (is (= 0 (cap/monotonic-now (:mono-clock r))))))

(deftest nil-means-not-granted
  (let [r (roots/roots-from-grant {} :wasi)]
    (is (nil? (:preopens r)))
    (is (nil? (:network r)))
    (is (nil? (:env r)))
    (is (nil? (:wall-clock r)))
    (is (nil? (:http-client r)))
    (is (= #{} (roots/granted-caps r)))))

(deftest bind-roots-installs-star-roots
  (let [r (roots/roots-from-grant {:clock :system} :wasi)]
    (roots/bind-roots! r)
    (is (identical? r cap/*roots*))
    (is (some? (:wall-clock cap/*roots*)))
    (roots/bind-roots! nil)
    (is (nil? cap/*roots*))))

(deftest check-world-passes-when-granted
  (let [r (roots/roots-from-grant sample-grant :wasi)]
    (roots/bind-roots! r)
    (let [have (roots/check-world! #{:fs :timer :random :fetch :net})]
      (is (contains? have "wasi:filesystem/types"))
      (is (contains? have "wasi:clocks/wall-clock"))
      (is (contains? have "wasi:http/outgoing-handler")))
    (roots/bind-roots! nil)))

(deftest check-world-fails-naming-the-capability
  (roots/bind-roots! (roots/roots-from-grant {:clock :system} :wasi))
  (let [msg (thrown-msg #(roots/check-world! #{:fs}))
        data (thrown-data #(roots/check-world! #{:fs}))]
    (is (string? msg))
    (is (re-find #"program requires :fs \(wasi:filesystem/types\)" msg))
    (is (re-find #"host serves" msg))
    (is (= "wasi:filesystem/types" (:capability data)))
    (is (= "missing-grant" (:code data))))
  (roots/bind-roots! nil))

(deftest check-world-on-unbound-roots
  (roots/bind-roots! nil)
  (let [data (thrown-data #(roots/check-world! #{"wasi:random/random"}))]
    (is (= "wasi:random/random" (:capability data)))
    (is (= "missing-grant" (:code data)))))

(deftest star-roots-is-host-bound
  (is (= true (:vs/host-bound (meta #'cap/*roots*)))))
