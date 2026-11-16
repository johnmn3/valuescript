;; P1 — bodies.cljc API shapes (S2 §8 P1), JVM file-hosting mailbox.
;; One JVM process; the tree's own hosting shape (cohost.atom-eve-file
;; over a fresh domain dir), bodies :a and :b in one process, pump =
;; serve both inboxes via bodies/serve-turn.
;; Modes: "new" = all legs (call-async/await/serve-turn + call legs);
;;        "old" = the call legs only, against the pre-refactor file.
;; The CALL-* / ERR-CALL-* / TIMEOUT-CALL-* lines are byte-compared
;; across the two modes by the driver.
(require '[cohost.atom-eve-file :as hosting]
         '[cohost.hosts.auto] ;; install this seat's host adapter:
                              ;; eval-request's error path needs it
         '[cohost.bodies :as bodies])

(def mode (first *command-line-args*))
(def dir (System/getenv "MB_DIR"))
(hosting/install! {:dir dir})
(def mb (bodies/mailbox-atoms dir [:a :b]))
;; serve-turn is under test in "new" mode; the pre-refactor file has
;; no serve-turn var at all (a direct reference would fail COMPILING
;; in "old" mode), so it is resolved at runtime here. "old" mode
;; hand-rolls the identical construction (a body-local state atom +
;; serve-once!) — serve-turn's own shape.
(def serve-turn* (when (= mode "new") (resolve 'cohost.bodies/serve-turn)))
(def serve-a (if serve-turn*
               (serve-turn* mb :a)
               (let [st (atom {:processed #{}})]
                 (fn [] (bodies/serve-once! mb :a st)))))
(def serve-b (if serve-turn*
               (serve-turn* mb :b)
               (let [st (atom {:processed #{}})]
                 (fn [] (bodies/serve-once! mb :b st)))))
(def pump-calls (atom 0))
(def pump (fn [] (swap! pump-calls inc) (serve-a) (serve-b) nil))
(def sleep-serves (atom 0))
(def sleep-serve (fn [_ms] (swap! sleep-serves inc) (serve-b) nil))
(def sleep-count (atom 0))
(def sleep-never (fn [_ms] (swap! sleep-count inc) nil))

(defn ex-lines [label f]
  (try (println label "NO-THROW" (pr-str (f)))
       (catch clojure.lang.ExceptionInfo e
         (println (str label "-DATA=") (pr-str (dissoc (ex-data e) :id)))
         (println (str label "-MSG=") (ex-message e)))))

;; ---- call legs (both modes; the regression surface) ----
(println "CALL-FORM=" (pr-str (bodies/call mb :a :b "(+ 40 2)" {:sleep sleep-serve})))
(println "CALL-CID=" (pr-str (bodies/call mb :a :b nil {:sleep sleep-serve
                                                        :cid 'clojure.core/+
                                                        :args [40 2]})))
(ex-lines "ERR-CALL" #(bodies/call mb :a :b "(/ 1 0)" {:sleep sleep-serve}))
(ex-lines "TIMEOUT-CALL" #(bodies/call mb :a :b "(+ 1 1)" {:sleep sleep-never
                                                            :timeout-ms 500
                                                            :poll-ms 100}))
(println "TIMEOUT-CALL-SLEEPS=" @sleep-count)

(when (= mode "new")
  ;; ---- async legs (vars resolved at runtime: the pre-refactor
  ;; namespace lacks them, and "old" mode must still compile) ----
  (let [call-async (resolve 'cohost.bodies/call-async)
        await (resolve 'cohost.bodies/await)
        t (call-async mb :a :b {:form "(+ 40 2)"})]
    (println "TICKET-FLAG=" (:cohost.bodies/ticket t))
    (println "TICKET-TO=" (:to t))
    (println "TICKET-ID-Head=" (subs (:id t) 0 2))
    (println "ASYNC-FORM=" (pr-str (await mb t {:pump pump})))
    (println "ASYNC-CID=" (pr-str (await mb (call-async mb :a :b {:cid 'clojure.core/+ :args [40 2]})
                                         {:pump pump})))
    (println "ASYNC-VAR=" (pr-str (await mb (call-async mb :a :b {:var 'clojure.core/+ :args [20 22]})
                                         {:pump pump})))
    (ex-lines "ERR-AWAIT" #(await mb (call-async mb :a :b {:form "(/ 1 0)"})
                                  {:pump pump}))
    ;; ---- timeout leg: pump counts but never serves -> exactly
    ;; :timeout-turns pump calls before the throw ----
    (let [n (atom 0)
          pump-never (fn [] (swap! n inc) nil)
          t2 (call-async mb :a :b {:form "(+ 9 9)"})]
      (ex-lines "TIMEOUT-AWAIT" #(await mb t2 {:pump pump-never :timeout-turns 5}))
      (println "TIMEOUT-AWAIT-PUMPS=" @n))
    ;; ---- callback leg (D-T4): :b's served form call-asyncs :a and
    ;; awaits it with the shared pump while :a awaits :b ----
    (let [form (str "(let [t (cohost.bodies/call-async user/mb :b :a {:form \"(+ 1 2)\"})]"
                    " {:callback (cohost.bodies/await user/mb t {:pump user/pump})})")
          t3 (call-async mb :a :b {:form form})]
      (println "CALLBACK=" (pr-str (await mb t3 {:pump pump :timeout-turns 100}))))))

(hosting/close-hosting!)
(println (if (= mode "new") "BODIES-API DONE" "BODIES-API OLD DONE"))
