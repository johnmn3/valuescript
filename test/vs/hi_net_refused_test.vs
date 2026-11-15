;; work: L15 host-interop · constraint: C25
;; VSv1 citation: vs.fetch (1b37d45e:src/vs/stdlib/fetch.js), vs.net.*; vs/docs/architecture.md §Host capabilities: "a .vs
;; fallback that fails loudly where the group is absent". Under stock `vs test` no host bridge serves any op family, so
;; the call fails by name. The served behaviour is L18's drivers (vs/test-hosts/).
(ns hi-net-refused-test
  "L15 C25: vs.fetch and vs.net fail loudly, naming the missing op family, where no host serves it."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.fetch :as fetch]
            [vs.net :as net]))

(defn- msg [g] (try (g) nil (catch :default e (ex-message e))))

(deftest hi-c25-fetch-refused-without-a-host
  (is (re-find #"no host serves op family :fetch" (str (msg (fn [] (fetch/fetch "http://x/")))))))

(deftest hi-c25-net-refused-without-a-host
  (is (re-find #"no host serves op family :net" (str (msg (fn [] (net/listen 0))))))
  (is (re-find #"no host serves op family :net" (str (msg (fn [] (net/connect "127.0.0.1" 9)))))))
