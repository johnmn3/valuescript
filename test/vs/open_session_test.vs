(ns open-session-test
  "A compile session begun with the core's bundle while the front still reads the program (vs.main.open-session): it is given
   the stream a session of its own would get, whole, and where that does not hold it answers nil and leaves nothing. Taken
   through its requests a file at a time, it is at the next file while the front works on the one before."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.open-session :as open]
            [vs.toolchain.session :as ses]))

(defn- fake
  "a process that answers each request with a row, as a file: -> [io log]. dies-after: it takes that many writes, then none;
   rows: what it answers when it ends, else a row a request"
  [{:keys [dies-after no-start rows]}]
  (let [log (atom {:taken [] :files {} :events []})
        ev (fn [e] (swap! log update :events conj e))]
    [{:open! (fn [argv out] (when no-start (throw (ex-info "no such program" {})))
               (swap! log update :files assoc out "") (ev [:open argv]) {:out out})
      :write! (fn [h t] (when (and dies-after (>= (count (:taken @log)) dies-after)) (throw (ex-info "EPIPE" {}))) (swap! log update :taken conj t))
      :end! (fn [{:keys [out]}] (ev :end) (swap! log update :files assoc out (or rows "I 1 9 1 1 1 1 -\nD 3 0 0 1 1 9 -\n")) {:exit 0 :signal nil})
      :kill! (fn [_] (ev :kill))
      :said (fn [_] "said\n")
      :text (fn [p] (get-in @log [:files p]))
      :gone! (fn [p] (swap! log update :files dissoc p))}
     log]))

(def steps [[:inst "core.vsrb"] [:inst "rest.vsrb"] [:inst "types.vsrb"] [:file "a.vs" "(ns a)" "a.vs"] [:file "b.vs" "(ns b \"ä\")" "b.vs"]])
(def stream (:stream (ses/run-requests steps)))
(def core-part (ses/request "inst" 1 "core.vsrb"))

(deftest the-session-gets-the-stream-of-a-whole-one
  (let [[io log] (fake {}) s (open/open! io ["session"] "out" core-part)]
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
    (let [[io log] (fake {}) s (open/open! io ["session"] "out" core-part)]
      (is (nil? (open/finish! s (:stream (ses/run-requests (vec (cons [:eval "(ns user)"] steps)))))))
      (is (= [core-part] (:taken @log)) "it is given nothing more")
      (is (= :kill (peek (:events @log))))
      (is (= {} (:files @log)))))
  (testing "it ended before it answered the first request"
    (let [[io log] (fake {:dies-after 1 :rows ""}) s (open/open! io ["session"] "out" core-part)]
      (is (nil? (open/finish! s stream)))
      (is (= {} (:files @log)))))
  (testing "it could not be started, or took nothing"
    (let [[io log] (fake {:no-start true})] (is (nil? (open/open! io ["session"] "out" core-part))) (is (= {} (:files @log))))
    (let [[io log] (fake {:dies-after 0})] (is (nil? (open/open! io ["session"] "out" core-part))) (is (= {} (:files @log))) (is (= :kill (peek (:events @log)))))))

(deftest a-session-that-ended-later-says-why
  ;; as a whole session's would: the caller reports its rows, and does not compile the program a second time
  (let [[io _] (fake {:dies-after 1 :rows "I 1 9 1 1 1 1 -\nE 4 2 no memory left in the slab\n"}) s (open/open! io ["session"] "out" core-part)]
    (is (= "I 1 9 1 1 1 1 -\nE 4 2 no memory left in the slab\n" (:out (open/finish! s stream))))))

(deftest one-not-needed-leaves-nothing
  (let [[io log] (fake {}) s (open/open! io ["session"] "out" core-part)]
    (is (nil? (open/drop! s)))
    (is (= {} (:files @log)))
    (is (= :kill (peek (:events @log))))))

;; ── a file at a time ──
(def files [[:inst "core.vsrb"] [:inst "types.vsrb"] [:file "a.vs" "(ns a)" "lib%a.vs"] [:load "facts-1.src" "x"] [:inst "unit-1.vsrb"] [:file "b.vs" "(ns b)" "lib%b.vs"] [:inst "bundle-c.vsrb"] [:file "c.vs" "(ns c)" "c.vs"]])
(def parts (ses/part-requests files))

(deftest the-requests-of-a-file-end-in-its-part
  (is (= [nil [6 "lib%a.vs" "a.vs"] [12 "lib%b.vs" "b.vs"] [17 "c.vs" "c.vs"] nil] (mapv :file parts)))
  (is (= [["inst" 1] ["inst" 2] ["emit" 3] ["part" 4]] (:reqs (first parts))) "what comes before the first file is a part no file made")
  (is (= [["eval" 5] ["load" 6] ["emit" 7] ["part" 8]] (:reqs (second parts))))
  (is (= [["load" 9] ["inst" 10] ["eval" 11] ["load" 12] ["emit" 13] ["part" 14]] (:reqs (nth parts 2))) "what a file is given goes with it")
  (is (= [[] [] [10] [15]] (mapv :insts (butlast parts))))
  (is (= [4 8 14 19 nil] (mapv :part parts)))
  (is (= (str (ses/request "eval" 5 "(ns a)") (ses/request "load" 6 "a.vs") (ses/request "emit" 7 "") (ses/request "part" 8 "")) (:text (second parts))))
  (is (= (ses/request "quit" 20 "") (:text (last parts)))))

(defn- slow
  "a session that answers one part each time it is waited for, out of the requests it was given: -> [io log]. ends-at: it ends
   instead of answering that part, having said why; refuses: it answers that part with an E row and writes no file; tears: a part's rows come in two"
  [{:keys [ends-at refuses tears]}]
  (let [log (atom {:in "" :out nil :files #{} :events [] :torn nil :over? false})
        rows-of (fn [p] (str (str/join (map (fn [[op id]] (str (if (= op "inst") "I " "D ") id " 0 0 1 1 1 1 -\n")) (:reqs p)))))
        step (fn [l]
               (let [n (count (:done l [])) p (nth parts n nil) given (apply str (map :text (take (inc n) parts)))]
                 (cond (:torn l) (-> l (update :out str (:torn l)) (assoc :torn nil))
                       (:over? l) l
                       (= (:part p) ends-at) (-> l (update :out str "E 11 2 no memory left in the slab\n") (assoc :over? true))
                       (and (= (:part p) refuses) refuses (str/starts-with? (:in l) given))
                       (-> l (update :out str "E " refuses " 2 no part\n") (assoc :done (conj (:done l) refuses)))
                       (and (:part p) (str/starts-with? (:in l) given))
                       (let [r (rows-of p) h (quot (count r) 2) l (-> l (update :files conj (str "p" (:part p))) (assoc :done (conj (:done l []) (:part p))))]
                         (if tears (-> l (update :out str (subs r 0 h)) (assoc :torn (subs r h))) (update l :out str r)))
                       :else l)))]
    [{:open! (fn [_ _] (swap! log assoc :out "") {})
      :write! (fn [_ t] (swap! log (fn [l] (-> l (update :in str t) (update :events conj [:given (count (:done l []))])))))
      :ended? (fn [_ _] (swap! log step) (:over? @log))
      :there? (fn [f] (contains? (:files @log) f))
      :end! (fn [_] (swap! log assoc :over? true) {:exit (if ends-at 120 0) :signal nil})
      :kill! (fn [_] (swap! log update :events conj :kill))
      :said (fn [_] "said\n")
      :text (fn [_] (:out @log))
      :gone! (fn [_] (swap! log assoc :out nil))}
     log]))
(defn- file-of [id] (str "p" id))
(defn- through [io first-part f] (let [seen (atom []) r (open/through! (open/open! io ["session"] "out" first-part) parts file-of (fn [p t] (swap! seen conj [(:part p) t]) (f p)))] [r @seen]))

(deftest each-part-is-taken-while-the-session-goes-on
  (doseq [o [{} {:tears true}] begun [(ses/request "inst" 1 "core.vsrb") (:text (first parts))]]
    (let [[io log] (slow o) ahead (atom []) [r seen] (through io begun (fn [p] (swap! ahead conj (str/includes? (:in @log) (ses/request "part" 8 ""))) nil))]
      (is (= {:exit 0 :signal nil :missing nil :rest "" :err "said\n"} r))
      (is (= [4 8 14 19] (map first seen)))
      (is (= "D 5 0 0 1 1 1 1 -\nD 6 0 0 1 1 1 1 -\nD 7 0 0 1 1 1 1 -\nD 8 0 0 1 1 1 1 -\n" (second (second seen))) "a part's rows are its own, whole")
      (is (= (apply str (map :text parts)) (:in @log)) "it got every request once, in order")
      (is (first @ahead) "the next file's requests were with it when the first part was taken")
      (is (nil? (:out @log))))))

(deftest a-part-that-stops-the-harvest
  (let [[io log] (slow {}) [r seen] (through io "" (fn [p] (when (= 8 (:part p)) :refused)))]
    (is (= {:stop :refused :err "said\n"} r))
    (is (= [4 8] (map first seen)) "none after it is taken")
    (is (= :kill (peek (:events @log))))
    (is (nil? (:out @log)))))

(deftest a-part-the-session-refuses-is-taken-too
  ;; else the front waits for a file that does not come, and the session for requests
  (let [[io _] (slow {:refuses 8}) [r seen] (through io "" (fn [p] (when (= 8 (:part p)) :refused)))]
    (is (= [[8 "E 8 2 no part\n"]] (rest seen)))
    (is (= :refused (:stop r)))))

(deftest a-session-that-ended-in-a-file
  (let [[io _] (slow {:ends-at 14}) [r seen] (through io "" (fn [_] nil))]
    (is (= [4 8] (map first seen)) "the files before it were taken")
    (is (= {:exit 120 :signal nil :missing 14 :rest "E 11 2 no memory left in the slab\n" :err "said\n"} r)))
  (let [[io log] (slow {:ends-at 4}) [r seen] (through io "" (fn [_] nil))]
    (is (nil? r) "one that answered nothing is run again")
    (is (= [] seen))
    (is (nil? (:out @log)))))
