;; Route 2 (multi-bodied cohost, operator (v) ruling): JVM-family body
;; of the three-body Phase-0 run. The SAME script runs on both JVM
;; bodies — the reference body (stock JDK + Clojure CLI) and the
;; native body (stock Clojure on OpenLDK) — differing only in
;; MB_BODY. Bodies: :ldk (native JVM), :jvm (reference JVM),
;; :lpy (basilisk, body.lpy). One shared Eve domain at MB_DIR.
;;
;; Choreography (deadlock-free ring, no intra-body concurrency):
;;   every body: install hosting, mint the program atom FIRST
;;   (bank-2 mint order), tag it with its own key, open the
;;   mailbox atoms, wait until all three tags are visible.
;;   mailbox ring :ldk -> :jvm -> :lpy -> :ldk, sequenced:
;;     :ldk calls :jvm, then serves 1 (from :lpy)
;;     :jvm serves 1 (from :ldk), then calls :lpy
;;     :lpy serves 1 (from :jvm), then calls :ldk
;;   final: value + root-digests at quiescence.
(require '[cohost.atom-eve-file :as hosting]
         '[cohost.atom :as atom-layer]
         '[cohost.bodies :as bodies])

(def dir (System/getenv "MB_DIR"))
(def body (keyword (System/getenv "MB_BODY")))
(def all-bodies [:ldk :jvm :lpy])
(def tag-values {:ldk 100 :jvm 42 :lpy 7})
(def sleep (fn [ms] (Thread/sleep ms)))

(defn wait-for-tags [prog]
  (loop [polls 0]
    (let [by (:by (atom-layer/deref-atom prog))]
      (cond (every? #(contains? by %) all-bodies) true
            (> polls 24000) false
            :else (do (sleep 100) (recur (inc polls)))))))

(defn serve-until [mb n]
  (let [state (atom {:processed #{}})]
    (loop [served 0 polls 0]
      (if (or (>= served n) (> polls 24000))
        served
        (let [k (bodies/serve-once! mb body state)]
          (when (zero? k) (sleep 100))
          (recur (+ served k) (inc polls)))))))

(defn run []
  (hosting/install! {:dir dir})
  (let [prog (atom-layer/make-atom {:step 0 :trail [] :by {}})]
    (atom-layer/swap-atom! prog
                           (fn [v] (-> v (update :step inc)
                                       (update :trail conj body)
                                       (assoc-in [:by body] (get tag-values body)))))
    (let [mb (bodies/mailbox-atoms dir all-bodies)
          tags-ok (wait-for-tags prog)
          _ (println (str (name body) " TAGS-OK=" tags-ok))
          call-result
          (case body
            :ldk (let [r (bodies/call mb :ldk :jvm "(+ 40 2)"
                                      {:sleep sleep :timeout-ms 2400000})
                       served (serve-until mb 1)]
                   {:call r :served served})
            :jvm (let [served (serve-until mb 1)
                       r (bodies/call mb :jvm :lpy "{:from-lpy (+ 20 22)}"
                                      {:sleep sleep :timeout-ms 2400000})]
                   {:call r :served served})
            (throw (ex-info "body.clj serves JVM-family bodies only" {:body body})))]
      (println (str (name body) " VALUE=" (pr-str (atom-layer/deref-atom prog))))
      (println (str (name body) " DIGESTS=" (pr-str (hosting/root-digests prog))))
      (println (str (name body) " CALL=" (pr-str (:call call-result))))
      (println (str (name body) " SERVED=" (:served call-result)))
      (println (str (name body) " STATE=" (pr-str (hosting/hosting-state)))))
    (hosting/close-hosting!)
    (println (str (name body) " DONE"))))

(try
  (run)
  (System/exit 0)
  (catch Throwable t
    (println (str (name body) " ERROR=" (.getName (class t)) " " (.getMessage t)))
    (.printStackTrace t)
    (System/exit 1)))
