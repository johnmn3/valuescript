;; Route 2 (several JavaBox hosts, common memory): one body's program.
;; Every host runs this same script in its own JavaBox JVM; /body.edn
;; names the body's key and its part in the Phase-0 program:
;;   serve  mint the program atom first, tag it, arm the mailbox,
;;          print READY, answer two requests, wait for the caller's tag
;;   call   mint the same atom (same mint order), tag it, round-trip
;;          two cohost.bodies calls to the serving body
;;   read   join, read, digest (the snapshot-join leg)
;; All bodies print VALUE and DIGESTS at quiescence.
;;
;; One-thread roles (Phase 2, TOPOLOGY D-T1/D-T2): the pump is the
;; host's; this program exposes turns and never loops.
;;   sister         serve body: the FIRST -main invocation is the
;;                  boot turn (install, mint, tag, open the mailbox,
;;                  register a bodies/serve-turn, print SISTER-READY,
;;                  return); every later invocation is ONE serve
;;                  turn. Hosting is NOT closed between turns; the
;;                  final turn (cfg :expect requests served) prints
;;                  VALUE/DIGESTS and SISTER-DONE.
;;   sister-contend contention shape: boot turn as above; each turn
;;                  performs 50 swaps on the program atom (300 in
;;                  all), marks [:done me], and at quiescence with
;;                  the peer prints N=/VALUE/DIGESTS/SISTER-DONE.
;;   peer-async     the originator for the one-thread measurement:
;;                  originates call-async/await exchanges (cid, var,
;;                  the callback form, then a 27-call cost series)
;;                  against the sister, serving its own inbox from
;;                  its await pump (D-T4 on the caller side). A
;;                  process-shaped role: it runs on its own thread
;;                  (a Worker) and may pause.
;;   peer-contend   peer-contend: 300 swaps at once, mark done,
;;                  serve/watch until the sister is done.
;; A served form may itself originate a call (callback-form below):
;; it awaits through sister-pump, a single park — in the selective
;; image Thread/sleep suspends the fiber and the host pump resumes
;; it from the offer queue. A serve pass that parks has RETURNED
;; to the host, not finished; the host starts a new serve pass
;; only when no fiber of this body is suspended.
;;
;; Mint contract (S2 §5.2): every role mints the program atom
;; FIRST, then opens the mailbox via bodies/mailbox-atoms, in the
;; same sequence — the names bind the same shared atoms in every
;; body. Do not reorder.
(ns route2.body
  "Route 2 (several JavaBox hosts, common memory): one body's program,
   as a namespace so the pre-compile step (precompile.sh) compiles it
   with everything it loads — a script handed to clojure.main is read,
   analysed and compiled by the interpreted JVM at every start."
  (:gen-class)
  (:require [cohost.atom-eve-sab :as hosting]
            [cohost.atom :as atom-layer]
            [cohost.bodies :as bodies]
            [cohost.adapter :as adapter]
            ;; the seat's own adapter: requiring it installs it, for
            ;; every role (one installer per body; the boot role below
            ;; must not also load cohost.hosts.auto -- install! resets,
            ;; and the JVM adapter would silently retake the boot)
            [cohost.hosts.teavm]
            ;; the Phase 3 invoke-member service: required at load so
            ;; the AOT image carries it and the var is resident before
            ;; this body serves (SIS-1/SIS-2, cohost.teavm-sister)
            [cohost.teavm-sister]
            [eve.region :as region]
            [eve.digest])
  (:import [BodyCfg]))

(defn- pause
  "Wait ms milliseconds on the guest clock. Thread.sleep on wasm-gc
   suspends into teavmAsync, which the C host does not resume, so the
   poll loops wait on currentTimeMillis instead."
  [ms]
  (let [end (+ (System/currentTimeMillis) (long ms))]
    (loop []
      (when (< (System/currentTimeMillis) end) (recur)))))

(defn call2
  "The second exchange value, applied as a var. The form text that
   names this map is what T0 would eval; this seat applies the var."
  []
  {:doubled (* 2 21) :from-peer (+ 1 2 3)})

(defprotocol G14P (g14-op [this]))
(deftype G14Prebuilt [n]
  G14P
  (g14-op [_] (inc n)))
(defn g14-fn [x] (* x 3))
(defmulti g14-mm identity)
(def g14-make ->G14Prebuilt)

(defn g14-bind!
  "The run-time act: point the vars at classes compiled with this
   image. Nothing here calls defineClass."
  []
  (alter-var-root #'g14-fn (fn [f] f))
  (extend String G14P {:g14-op (fn [_] :from-string)})
  (defmethod g14-mm :live [_] :from-a)
  (alter-var-root #'g14-make (constantly ->G14Prebuilt)))

(defn g14-call []
  {:fn (g14-fn 14)
   :proto (g14-op "x")
   :mm (g14-mm :live)
   :type (g14-op (g14-make 41))
   :epoch 1})

(defonce ^:private sister-state
  ;; One-thread roles only: {:mb :me :peer :serve :served :expect
  ;; :swaps :done} after the boot turn. A host atom local to this
  ;; body — the registration record the pump turns read. Not Eve
  ;; state, never in the region.
  (atom nil))

(defn- sister-pump
  "The in-body pump handed to bodies/await by forms this body
   serves: one park. Every other turn belongs to the host pump,
   which resumes this fiber from its offer queue; new requests to
   this body queue in its inbox until the current serve pass
   completes (a body's serve turn is one quantum)."
  []
  (Thread/sleep 1))

(defn callback-answer
  "The value the peer answers a callback with: a plain fn, invoked
   through a :var request (the in-body working surface — see
   callback-form)."
  []
  3)

(defn callback-form
  "The D-T4 probe, served by the sister: call-async the peer and
   await its reply through the pump, while the peer is itself
   inside await on this very call. Returns {:callback v}. Both
   hops are :var requests, not :form: an in-body :form eval
   compiles the form and dies on this seat (measured in the
   one-pump harness: 'defineClass: no runtime class definition
   (outer: Syntax error compiling fn*)' from the sister's serve
   of the form shape) — :var invokes the fn directly, which is
   the surface the Phase-0 exchange proved in-body."
  []
  (let [s @sister-state
        t (bodies/call-async (:mb s) (:me s) (:peer s) {:var 'route2.body/callback-answer :args []})]
    {:callback (bodies/await (:mb s) t {:pump sister-pump
                                        :timeout-turns 100000})}))

;; ------------------------------------------------------------------
;; Phase 3 (Lane L): the invoke service's client shapes. The peer
;; roles below play the VS client: a local shim registry answers
;; the shimmed surface in the peer's own runtime (the stand-in for
;; VS's shim space — under the shim-boundary rule those calls
;; produce NO mailbox traffic and never wake the sister), and only
;; a miss escalates, as a :var call to
;; cohost.teavm-sister/invoke-member over the bodies binding.
;; ------------------------------------------------------------------

(def ^:private shim-registry
  {["java.lang.String" "toUpperCase"] (fn [s] (.toUpperCase ^String s))
   ["java.lang.String" "length"]     (fn [s] (.length ^String s))
   ["java.lang.Math" "max"]          (fn [a b] (Math/max (long a) (long b)))})

(def ^:private svc-var 'cohost.teavm-sister/invoke-member)

(defn- svc-call
  "One service descriptor over the sync (process) binding."
  [mb me peer desc]
  (bodies/call mb me peer nil {:var svc-var :args [desc]
                               :sleep (fn [ms] (pause ms))
                               :timeout-ms 120000}))

(defn -main [& _]
  (println "MARK required") (.flush System/out)
  ;; The host writes this body's settings to /body.edn in the JVM's own
  ;; file system (environment variables do not reach a JavaBox JVM —
  ;; measured: System/getenv answered nil for every one the host set).
  (def cfg (read-string (try (slurp "/body.edn")
                             (catch Throwable _ (BodyCfg/text)))))
  (def dir (:dir cfg))
  (def me (:body cfg))
  (def peer (:peer cfg))
  (def role (:role cfg))
  (def tag-value (:tag cfg))
  (defn say [& xs] (println (apply str (name me) " " (interpose " " xs))) (.flush System/out))
  (def t0 (System/nanoTime))
  ;; the adapter is cohost.hosts.teavm, installed at load by the require
  ;; above -- the private stub map that stood here (the 13 required keys,
  ;; read-forms/refer-from-core! nil, transient? false) is deleted: its
  ;; wrong answers were invisible, and the boot path never ran on it
  ;; Boot is once per image, not once per -main entry: the
  ;; one-thread roles re-enter -main on every pump turn, and a
  ;; re-install/re-mint per entry is not idempotent in the region --
  ;; each mint takes a fresh atom slot and the directory exhausts
  ;; (measured in the one-pump harness: "mmap-atom: no free atom
  ;; slot" before a 30-request exchange finished). Process roles
  ;; enter once, so their boot sequence is unchanged.
  (defonce ^:private boot-once (atom nil))
  (def prog (or (:prog @boot-once)
                (do (hosting/install! {:dir dir})
                    (:prog (reset! boot-once
                                   {:prog (atom-layer/make-atom {:step 0 :trail [] :by {}})})))))
  (say "OPENED-MS=" (quot (- (System/nanoTime) t0) 1000000))
  (defn wait-for-tag [k]
    (loop [polls 0]
      (when (and (not (contains? (:by (atom-layer/deref-atom prog)) k)) (< polls 1200))
        (pause 100)
        (recur (inc polls)))))
  (defn tag! []
    (atom-layer/swap-atom! prog (fn [v] (-> v (update :step inc) (update :trail conj me) (assoc-in [:by me] tag-value)))))
  (def outcome (case role
    "serve"
    (let [_ (tag!)
          mb (bodies/mailbox-atoms dir [me peer])
          state (atom {:processed #{}})]
      (say "READY")
      (let [served (loop [n 0 polls 0]
                     (let [n (+ n (bodies/serve-once! mb me state))]
                       (if (or (>= n 2) (> polls 3000)) n (do (pause 50) (recur n (inc polls))))))]
        (say "SERVED=" served))
      (wait-for-tag peer))

    "call"
    (let [_ (say "VALUE-BEFORE=" (pr-str (atom-layer/deref-atom prog)))
          _ (tag!)
          mb (bodies/mailbox-atoms dir [peer me])
          sleep (fn [ms] (pause ms))
          t (System/nanoTime)
          r1 (bodies/call mb me peer nil {:cid 'clojure.core/+ :args [40 2]
                                         :sleep sleep :timeout-ms 120000})
          ms1 (quot (- (System/nanoTime) t) 1000000)
          r2 (bodies/call mb me peer nil {:var 'route2.body/call2 :args []
                                         :sleep sleep :timeout-ms 120000})]
      (say "CALL1=" (pr-str r1))
      (say "CALL2=" (pr-str r2))
      (say "CALL1-MS=" ms1)
      (wait-for-tag peer))

    ;; Contention: both JVMs increment one counter at the same time,
    ;; N swaps each; the count must come out exact.
    ("contend-first" "contend-second")
    (let [n 300
          _ (tag!)
          _ (when (= role "contend-first") (say "READY") (wait-for-tag peer))
          t (System/nanoTime)]
      (dotimes [_ n] (atom-layer/swap-atom! prog update :n (fnil inc 0)))
      (say "SWAPS=" n)
      (say "SWAP-MS=" (format "%.2f" (/ (/ (- (System/nanoTime) t) 1e6) n)))
      (atom-layer/swap-atom! prog assoc-in [:done me] true)
      (loop [polls 0]
        (when (and (not (get-in (atom-layer/deref-atom prog) [:done peer])) (< polls 3000))
          (pause 100)
          (recur (inc polls))))
      (say "N=" (:n (atom-layer/deref-atom prog))))

    ;; Limits, one host: the cost of a durable swap, and how large a
    ;; value set the domain carries before a window's reservation.
    "limits"
    (let [rt (Runtime/getRuntime)]
      (doseq [n [50 200]]
        (let [t (System/nanoTime)]
          (dotimes [_ n] (atom-layer/swap-atom! prog update :n (fnil inc 0)))
          (say "LIMIT-SWAP-MS=" (format "%.2f" (/ (/ (- (System/nanoTime) t) 1e6) n)) "n=" n)))
      (let [chunk (apply str (repeat (* 4 1024 1024) \x))
            big (atom-layer/make-atom {})
            carried (loop [i 0]
                      (if (>= i 40)
                        i
                        (if (try (atom-layer/swap-atom! big assoc i chunk) true
                                 (catch Throwable t
                                   (say "LIMIT-REFUSED-AT-MB=" (* 4 (inc i)) (.getName (class t)) (str (.getMessage t)))
                                   false))
                          (do (say "LIMIT-CARRIED-MB=" (* 4 (inc i))) (recur (inc i)))
                          i)))]
        (say "LIMIT-FINAL-CARRIED-MB=" (* 4 carried))
        (say "LIMIT-HEAP-MB=" (quot (.totalMemory rt) 1048576) "of" (quot (.maxMemory rt) 1048576))))

    ;; G1.14. Worker A binds the prebuilt classes and publishes the
    ;; map in the shared program atom. Worker B's next call is the
    ;; var g14-seen, which reads that atom.
    "g14-a"
    (do
      (tag!)
      (g14-bind!)
      (let [m (g14-call)]
        (atom-layer/swap-atom! prog assoc :g14 m :g14-epoch 1)
        (say "READY")
        (say "G14" (pr-str m))))

    "g14-b"
    (do
      (tag!)
      (loop [polls 0]
        (when (and (not= 1 (:g14-epoch (atom-layer/deref-atom prog))) (< polls 3000))
          (pause 50)
          (recur (inc polls))))
      (defn g14-seen [] (:g14 (atom-layer/deref-atom prog)))
      (say "G14" (pr-str (g14-seen))))

    ;; cohost's reference JVM target, inside this JavaBox: stock
    ;; clojure/core.clj booted by cohost on the Clojure this JVM runs
    ;; (Clojure on cohost on Clojure on JavaBox on wasm), then a small
    ;; program evaluated through it, then cohost's own battery.
    "cohost"
    (do
      (require 'cohost.hosts.teavm 'cohost.boot 'cohost.battery)
      (say "MARK cohost-required")
      (let [eval-str (resolve 'cohost.boot/eval-str)
            root "/cohost-res/clojure-1.12.0"
            t (System/nanoTime)]
        ;; :cohost-snapshot — start from the recorded boot compiled into
        ;; the jar (cohost's own snapshot recorder and emitter, then the
        ;; pre-compile step) instead of booting core.clj here.
        (if (:cohost-snapshot cfg)
          ((resolve 'cohost.boot/boot-from-snapshot!) {:root root})
          ((resolve 'cohost.boot/boot!) {:root root}))
        ((resolve 'cohost.boot/make-user-ns!))
        (say "COHOST-BOOT-MS=" (quot (- (System/nanoTime) t) 1000000) (if (:cohost-snapshot cfg) "(from the precompiled recorded boot)" "(booting core.clj)"))
        (say "ADAPTER=" (adapter/host-name))
        (doseq [src ["(reduce + (map inc (range 1000)))"
                     "(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 15)"
                     "(def a (atom {:n 0})) (swap! a update :n inc) (swap! a assoc :k [1 2]) @a"
                     "(clojure-version)"]]
          (let [t (System/nanoTime)
                v (try (eval-str src) (catch Throwable e (str "threw " (.getMessage e))))]
            (say "COHOST-EVAL=" (pr-str src) "=>" (pr-str v) "ms" (quot (- (System/nanoTime) t) 1000000))))
        (let [t (System/nanoTime)]
          (try ((resolve 'cohost.battery/run-battery!) eval-str)
               (catch Throwable e (say "COHOST-BATTERY-THREW=" (str e))))
          (say "COHOST-BATTERY-MS=" (quot (- (System/nanoTime) t) 1000000)))))

    ;; One-thread serve body: boot turn registers, later turns
    ;; serve once each. No loop, no pause, no tag wait in this arm.
    "sister"
    (let [s @sister-state]
      (if (nil? s)
        (do (tag!)
            (let [mb (bodies/mailbox-atoms dir [me peer])
                  serve (bodies/serve-turn mb me)]
              (reset! sister-state {:mb mb :me me :peer peer
                                    :serve serve :served 0
                                    :expect (or (:expect cfg) 3)
                                    :done false})
              (say "SISTER-READY serve-turn=registered inbox=cohost.bodies/inbox-" (name me) " peer=" peer))
            :sister)
        (if (:done s)
          :sister
          (let [n ((:serve s))
                total (+ (:served s) n)]
            (swap! sister-state assoc :served total)
            (say "SISTER-TURN served=" n "cum=" total)
            (when (>= total (:expect s))
              (swap! sister-state assoc :done true)
              (say "VALUE=" (pr-str (atom-layer/deref-atom prog)))
              (say "DIGESTS=" (pr-str (hosting/root-digests prog)))
              (say "SISTER-DONE"))
            :sister))))

    ;; One-thread contention: 300 swaps in 50-swap turns.
    "sister-contend"
    (let [s @sister-state]
      (if (nil? s)
        (do (tag!)
            (reset! sister-state {:mb nil :me me :peer peer
                                  :swaps 0 :done false})
            (say "SISTER-READY contend")
            :sister)
        (if (:done s)
          :sister
          ;; A turn swaps only the remaining count: an uncapped
          ;; 50-per-turn overshoots when the peer's done mark lands
          ;; late (measured: 350 sister swaps, N=650 in the one-pump
          ;; harness). At 300 a turn only watches for quiescence.
          (do (dotimes [_ (min 50 (- 300 (:swaps s)))]
                (atom-layer/swap-atom! prog update :n (fnil inc 0)))
              (let [n (min 300 (+ (:swaps s) 50))]
                (swap! sister-state assoc :swaps n)
                (when (>= n 300)
                  (atom-layer/swap-atom! prog assoc-in [:done me] true))
                (say "SISTER-TURN swaps=" n)
                (when (and (>= n 300)
                           (get-in (atom-layer/deref-atom prog) [:done peer]))
                  (swap! sister-state assoc :done true)
                  (say "N=" (:n (atom-layer/deref-atom prog)))
                  (say "VALUE=" (pr-str (atom-layer/deref-atom prog)))
                  (say "DIGESTS=" (pr-str (hosting/root-digests prog)))
                  (say "SISTER-DONE"))
                :sister)))))

    ;; The one-thread measurement's originator (own thread; serves
    ;; its own inbox from its await pump — D-T4 caller side).
    "peer-async"
    (let [_ (tag!)
          mb (bodies/mailbox-atoms dir [peer me])
          serve (bodies/serve-turn mb me)
          pump (fn [] (serve) (pause 5))
          t0 (System/nanoTime)
          v1 (bodies/await mb (bodies/call-async mb me peer {:cid 'clojure.core/+ :args [40 2]})
                           {:pump pump :timeout-turns 100000})
          ms1 (quot (- (System/nanoTime) t0) 1000000)]
      (say "PEER-CALL1=" (pr-str v1))
      (say "PEER-CALL1-MS=" ms1)
      (say "PEER-CALL2=" (pr-str (bodies/await mb (bodies/call-async mb me peer {:var 'route2.body/call2 :args []})
                                               {:pump pump :timeout-turns 100000})))
      (say "PEER-CALLBACK=" (pr-str (bodies/await mb (bodies/call-async mb me peer {:var 'route2.body/callback-form :args []})
                                                  {:pump pump :timeout-turns 100000})))
      (let [times (loop [i 0 acc []]
                    (if (>= i 27)
                      acc
                      (let [t (System/nanoTime)
                            _ (bodies/await mb (bodies/call-async mb me peer {:cid 'clojure.core/+ :args [40 2]})
                                            {:pump pump :timeout-turns 100000})]
                        (recur (inc i) (conj acc (quot (- (System/nanoTime) t) 1000000))))))]
        (say "PEER-CALLS-MS=" (pr-str times))
        (say "PEER-CALL-MEDIAN-MS=" (nth (sort times) 13))))

    ;; Contention peer (own thread): 300 swaps at once, then serve
    ;; and watch for the sister's done mark.
    "peer-contend"
    (let [_ (tag!)
          mb (bodies/mailbox-atoms dir [peer me])]
      (dotimes [_ 300] (atom-layer/swap-atom! prog update :n (fnil inc 0)))
      (atom-layer/swap-atom! prog assoc-in [:done me] true)
      (say "SWAPS= 300")
      (let [serve (bodies/serve-turn mb me)]
        (loop [polls 0]
          (when (and (not (get-in (atom-layer/deref-atom prog) [:done peer])) (< polls 3000))
            (serve)
            (pause 50)
            (recur (inc polls)))))
      (say "N=" (:n (atom-layer/deref-atom prog))))

    ;; Phase 3 service host (process binding): serve until cfg
    ;; :expect requests are processed, then the shared tail.
    "sister-serve"
    (let [_ (tag!)
          mb (bodies/mailbox-atoms dir [me peer])
          state (atom {:processed #{}})
          expect (or (:expect cfg) 0)]
      (say "READY")
      (loop [n 0 polls 0]
        (let [n (+ n (bodies/serve-once! mb me state))]
          (if (or (>= n expect) (> polls 8000))
            n
            (do (pause 25) (recur n (inc polls))))))
      (say "SERVED=" (count (:processed @state))))

    ;; Phase 3 falsifier client (process binding, sync call): the
    ;; SIS-1/SIS-2 shots through the real service, printed as
    ;; FALSIFY-* lines for the driver to judge per image arm.
    "peer-falsify"
    (let [_ (tag!)
          mb (bodies/mailbox-atoms dir [peer me])
          call (fn [desc] (svc-call mb me peer desc))
          rep (fn [label f]
                (say "FALSIFY-" label "="
                     (try (pr-str (f))
                          (catch Throwable e
                            (let [d (ex-data e)]
                              (if (:body-error d)
                                (str "BODY-ERROR " (get-in d [:body-error :error :class])
                                     " :: " (get-in d [:body-error :error :message]))
                                (str "THREW " (.getName (class e)) " :: " (.getMessage e))))))))]
      (rep "STATIC-LANG" #(call {:op :static :class "java.lang.Math" :member "max" :args [7 3]}))
      (rep "PARSEINT" #(call {:op :static :class "java.lang.Integer" :member "parseInt" :args ["42"]}))
      (rep "ARRAYLIST" #(let [al (call {:op :construct :class "java.util.ArrayList" :args []})
                              _ (call {:op :invoke :receiver al :member "add" :args ["alpha"]})
                              _ (call {:op :invoke :receiver al :member "add" :args ["beta"]})
                              n (call {:op :invoke :receiver al :member "size" :args []})
                              g (call {:op :invoke :receiver al :member "get" :args [0]})]
                          {:size n :first g :handle (:cohost/handle al)}))
      (rep "CRC32" #(let [c (call {:op :construct :class "java.util.zip.CRC32" :args []})
                          _ (call {:op :invoke :receiver c :member "update" :args [97]})]
                      (call {:op :invoke :receiver c :member "getValue" :args []})))
      (rep "THROWS" #(let [al (call {:op :construct :class "java.util.ArrayList" :args []})]
                       (call {:op :invoke :receiver al :member "get" :args [99]})))
      (rep "REFUSAL" #(call {:op :static :class "java.util.stream.Collectors" :member "toList" :args []}))
      ;; disposition (c) probes: :form eval in-body — a plain form,
      ;; then a class-defining form (defn), through bodies' own
      ;; :form leg (clojure.lang.Compiler eval).
      (rep "FORM-PLAIN" #(bodies/call mb me peer nil {:form "(+ 40 2)" :ns 'route2.body
                                                      :sleep (fn [ms] (pause ms))
                                                      :timeout-ms 120000}))
      (rep "FORM-DEFN" #(bodies/call mb me peer nil {:form "(do (defn p3-fn [x] (* x 3)) (p3-fn 14))"
                                                     :ns 'route2.body
                                                     :sleep (fn [ms] (pause ms))
                                                     :timeout-ms 120000}))
      (rep "HANDLES" #(let [sb (call {:op :construct :class "java.lang.StringBuilder" :args ["ab"]})
                            _ (call {:op :invoke :receiver sb :member "append" :args ["cd"]})
                            s (call {:op :invoke :receiver sb :member "toString" :args []})
                            r (call {:op :release :receiver sb})]
                        {:string s :release r}))
      (rep "STALE" #(let [sb (call {:op :construct :class "java.lang.StringBuilder" :args ["x"]})
                          _ (call {:op :release :receiver sb})]
                      (call {:op :invoke :receiver sb :member "toString" :args []}))))

    ;; Phase 3 client (one-thread binding): the boundary protocol.
    ;; Lib A lives entirely on the local shim registry (no sister
    ;; traffic, no wake); lib B escalates exactly at its first
    ;; unshimmed call; then the service round-trips, the census,
    ;; the named refusal, and the handle lifecycle (release, then
    ;; a stale invoke) ride call-async/await over the pump.
    "peer-sister"
    (let [_ (tag!)
          mb (bodies/mailbox-atoms dir [peer me])
          serve (bodies/serve-turn mb me)
          pump (fn [] (serve) (pause 5))
          esc (atom 0)
          woke (atom false)
          call (fn [desc]
                 (when-not @woke (reset! woke true) (say "WAKE-SISTER"))
                 (swap! esc inc)
                 (bodies/await mb (bodies/call-async mb me peer {:var svc-var :args [desc]})
                               {:pump pump :timeout-turns 100000}))
          local (fn [desc]
                  (let [f (get shim-registry [(:class desc) (:member desc)])
                        args (if (contains? desc :receiver-value)
                               (into [(:receiver-value desc)] (:args desc))
                               (:args desc))]
                    (apply f args)))
          route (fn [desc]
                  (if (contains? shim-registry [(:class desc) (:member desc)])
                    (local desc)
                    (call desc)))
          rep (fn [label f]
                (say "PEER-" label "="
                     (try (pr-str (f))
                          (catch Throwable e
                            (let [d (ex-data e)]
                              (if (:body-error d)
                                (str "BODY-ERROR " (get-in d [:body-error :error :class])
                                     " :: " (get-in d [:body-error :error :message]))
                                (str "THREW " (.getName (class e)) " :: " (.getMessage e))))))))]
      (let [a1 (route {:op :invoke :class "java.lang.String" :member "toUpperCase" :receiver-value "abc"})
            a2 (route {:op :invoke :class "java.lang.String" :member "length" :receiver-value "abcd"})
            a3 (route {:op :static :class "java.lang.Math" :member "max" :args [7 3]})]
        (say "PEER-LIB-A=" (pr-str {:upper a1 :len a2 :max a3}) " ESCALATIONS=" @esc))
      (rep "LIB-B" #(let [b1 (route {:op :invoke :class "java.lang.String" :member "toUpperCase" :receiver-value "abc"})
                          crc (call {:op :construct :class "java.util.zip.CRC32" :args []})
                          _ (call {:op :invoke :receiver crc :member "update" :args [97]})
                          v (call {:op :invoke :receiver crc :member "getValue" :args []})]
                      (str (pr-str {:upper b1 :crc v}) " ESCALATED-AT=2")))
      (rep "ARRAYLIST" #(let [al (call {:op :construct :class "java.util.ArrayList" :args []})
                              _ (call {:op :invoke :receiver al :member "add" :args ["alpha"]})
                              _ (call {:op :invoke :receiver al :member "add" :args ["beta"]})
                              n (call {:op :invoke :receiver al :member "size" :args []})
                              g (call {:op :invoke :receiver al :member "get" :args [0]})]
                          {:size n :first g}))
      (rep "STRINGBUILDER" #(let [sb (call {:op :construct :class "java.lang.StringBuilder" :args ["ab"]})
                                  _ (call {:op :invoke :receiver sb :member "append" :args ["cd"]})
                                  s (call {:op :invoke :receiver sb :member "toString" :args []})]
                              {:string s :handle (:cohost/handle sb)}))
      (rep "UUID" #(let [u (call {:op :static :class "java.util.UUID" :member "randomUUID" :args []})]
                     (call {:op :invoke :receiver u :member "toString" :args []})))
      (rep "CENSUS" #(let [c (call {:op :census})]
                       {:packages (:package-count c) :classes (:class-count c) :live (:live-handles c)}))
      (rep "REFUSAL" #(call {:op :static :class "java.util.stream.Collectors" :member "toList" :args []}))
      (rep "RELEASE-STALE" #(let [sb (call {:op :construct :class "java.lang.StringBuilder" :args ["x"]})
                                  r (call {:op :release :receiver sb})]
                              (try (call {:op :invoke :receiver sb :member "toString" :args []})
                                   {:release r :stale :not-refused}
                                   (catch Throwable e
                                     {:release r
                                      :stale (let [d (ex-data e)]
                                               (if (:body-error d)
                                                 (get-in d [:body-error :error :message])
                                                 (.getMessage e)))}))))
      (say "PEER-SISTER-DONE ESCALATIONS=" @esc))

    ;; Start-up timing only: open the domain and stop.
    "time" nil

    "read" nil))
  ;; One-thread arms print their own VALUE/DIGESTS on their final
  ;; turn and never close hosting between turns; every other role
  ;; ends with the shared tail.
  (when (not= outcome :sister)
    (say "VALUE=" (pr-str (atom-layer/deref-atom prog)))
    (say "DIGESTS=" (pr-str (hosting/root-digests prog)))
    (say "STATE=" (pr-str (hosting/hosting-state)))
    (hosting/close-hosting!)
    (say "DONE")))
