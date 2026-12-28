(ns session-pipes-test
  "vs.main.run's ended! and feed!: a session is sent its last requests while what it says is read. A pipe holds 64 KB each way:
   a session that fills its stderr before it reads is waited for by nobody but a reader of that stderr. MEASURED before
   (2026-12-28): the write waited for, `timeout` ended the program after 60 s; after: 0 of 15,934 records differ"
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.host :as h]
            [vs.main.run :as run]))

(defn- session [open script]
  (let [p (h/proc-open ["/bin/sh" "-c" script] {:in :pipe :out :null :err :pipe})]
    (swap! open assoc (:id p) {:err (:err p) :said [] :rid (h/net-read-request (:err p) 65536 :text)})
    p))

(def big (str/join (repeat 300 (str/join (repeat 1000 "r")))))

(deftest a-session-that-says-much-before-it-reads
  (let [open (atom {}) p (session open "head -c 300000 /dev/zero | tr '\\0' x >&2; n=$(wc -c); echo \" read $n\" >&2")]
    (#'run/feed! open (:in p) (h/request! [:net :write (:in p) big "text"]) [big "end"])
    (let [end (#'run/ended! open)]
      (is (= 0 (:exit end)))
      (is (= (:id p) (:id end)))
      (is (str/ends-with? (str/trim (:err end)) " read 600003"))
      (is (< 300000 (count (:err end)))))))

(deftest a-session-that-is-gone-ends
  (let [open (atom {}) p (session open "echo gone >&2; kill -9 $$")]
    (#'run/feed! open (:in p) (h/request! [:net :write (:in p) big "text"]) [big])
    (let [end (#'run/ended! open)]
      (is (not= 0 (:exit end)))
      (is (= "gone" (str/trim (:err end)))))))

