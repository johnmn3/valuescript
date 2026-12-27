(ns open-session-test
  "A compile session begun with the core's bundle while the front still reads the program (vs.main.open-session): it is given
   the stream a session of its own would get, whole, and where that does not hold it answers nil and leaves nothing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.open-session :as open]
            [vs.toolchain.session :as ses]))

(defn- fake
  "a process that answers each request with a row, as a file: -> [io log]. dies-after: it takes that many writes, then none;
   rows: what it answers when it ends, else a row a request"
  [{:keys [dies-after no-start rows]}]
  (let [log (atom {:taken [] :files {} :events []})
        ev (fn [e] (swap! log update :events conj e))]
    [{:open! (fn [argv out err] (when no-start (throw (ex-info "no such program" {})))
               (swap! log update :files assoc out "" err "said\n") (ev [:open argv]) {:out out})
      :write! (fn [h t] (when (and dies-after (>= (count (:taken @log)) dies-after)) (throw (ex-info "EPIPE" {}))) (swap! log update :taken conj t))
      :end! (fn [{:keys [out]}] (ev :end) (swap! log update :files assoc out (or rows "I 1 9 1 1 1 1 -\nD 3 0 0 1 1 9 -\n")) {:exit 0 :signal nil})
      :kill! (fn [_] (ev :kill))
      :text (fn [p] (get-in @log [:files p]))
      :gone! (fn [p] (swap! log update :files dissoc p))}
     log]))

(def steps [[:inst "core.vsrb"] [:inst "rest.vsrb"] [:inst "types.vsrb"] [:file "a.vs" "(ns a)" "a.vs"] [:file "b.vs" "(ns b \"ä\")" "b.vs"]])
(def stream (:stream (ses/run-requests steps)))
(def core-part (ses/request "inst" 1 "core.vsrb"))

(deftest the-session-gets-the-stream-of-a-whole-one
  (let [[io log] (fake {}) s (open/open! io ["session"] "out" "err" core-part)]
    (is (some? s))
    (is (= [core-part] (:taken @log)) "the core's install goes out at once")
    (let [r (open/finish! s stream)]
      (is (= stream (apply str (:taken @log))) "byte for byte the stream sent whole")
      (is (= 2 (count (:taken @log))))
      (is (= {:exit 0 :signal nil :out "I 1 9 1 1 1 1 -\nD 3 0 0 1 1 9 -\n" :err "said\n"} r))
      (is (= {} (:files @log)) "no file is left")
      (is (= [[:open ["session"]] :end] (:events @log))))))

(deftest what-does-not-hold-is-run-whole
  (testing "the stream begins with something else"
    (let [[io log] (fake {}) s (open/open! io ["session"] "out" "err" core-part)]
      (is (nil? (open/finish! s (:stream (ses/run-requests (vec (cons [:eval "(ns user)"] steps)))))))
      (is (= [core-part] (:taken @log)) "it is given nothing more")
      (is (= :kill (peek (:events @log))))
      (is (= {} (:files @log)))))
  (testing "it ended before it answered the first request"
    (let [[io log] (fake {:dies-after 1 :rows ""}) s (open/open! io ["session"] "out" "err" core-part)]
      (is (nil? (open/finish! s stream)))
      (is (= {} (:files @log)))))
  (testing "it could not be started, or took nothing"
    (let [[io log] (fake {:no-start true})] (is (nil? (open/open! io ["session"] "out" "err" core-part))) (is (= {} (:files @log))))
    (let [[io log] (fake {:dies-after 0})] (is (nil? (open/open! io ["session"] "out" "err" core-part))) (is (= {} (:files @log))) (is (= :kill (peek (:events @log)))))))

(deftest a-session-that-ended-later-says-why
  ;; as a whole session's would: the caller reports its rows, and does not compile the program a second time
  (let [[io _] (fake {:dies-after 1 :rows "I 1 9 1 1 1 1 -\nE 4 2 no memory left in the slab\n"}) s (open/open! io ["session"] "out" "err" core-part)]
    (is (= "I 1 9 1 1 1 1 -\nE 4 2 no memory left in the slab\n" (:out (open/finish! s stream))))))

(deftest one-not-needed-leaves-nothing
  (let [[io log] (fake {}) s (open/open! io ["session"] "out" "err" core-part)]
    (is (nil? (open/drop! s)))
    (is (= {} (:files @log)))
    (is (= :kill (peek (:events @log))))))
