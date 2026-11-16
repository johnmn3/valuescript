(ns cohost.bodies-client
  "cohost.bodies-client — the VS side of the sister binding (Phase 3,
   S3 §3). VS is primary; the TeaVM sister is the fallback runtime for
   the UNSHIMMED remainder of the java surface (John's shim-boundary
   rule, 2026-11-13): a member the shim registry answers never reaches
   this namespace; only a registry miss escalates.

   Port dependency: the VS bodies port (cohost.bodies over Eve mailbox
   atoms, peer set [:vs :teavm] per cohost.vs-legs) exposing a
   port-level call-async / await — bodies.cljc's protocol shapes with
   the mailbox plumbing held as the port's own state. This file is the
   escalation + Tier-B client over that port; it is additive and
   inert until the port lands and the compiler patches that call it
   (jobs/p3-sister/vs/) are applied under a dev-image mint.

   Wake discipline: the first escalation of a program wakes the
   sister (Phase 4 owns the lazy load machinery behind
   cohost.vs-legs' :load :lazy); this client only ever calls when a
   call site has already missed the shim space.")

;; The sister's invoke service (Phase 3, banked on the sister side as
;; cohost.teavm-sister/invoke-member) and the Tier-B form-eval entry
;; (the sister's booted cohost core — disposition (c): bodies' raw
;; :form eval is broken in-body at the Phase-3 pin, NPE /
;; defineClass; the boot core's eval-str is the proven surface).
(def sister-invoke-var "cohost.teavm-sister/invoke-member")
(def sister-eval-var "cohost.boot/eval-str")
(def sister-body :teavm)

;; Handles: a value born in the sister crosses back as
;; {:vs-type <fqcn> :cohost/handle <id>}. Lifetime is explicit
;; release or sister death ONLY (SIS-2) — release-handle! is the one
;; reclamation verb; nothing here scans or counts.
(defn handle-value? [v]
  (and (map? v) (contains? v :cohost/handle)))

(defn- check-arg
  "An argument crosses as: a plain Eve-representable value, a handle
   map (the service unwraps it), or NOT AT ALL — a shim instance
   ({:vs-type ...} without a handle) lives in the VS host and the
   sister cannot consume it (S3 §3.5, second edge). Refused by name
   on this side, never sent."
  [a]
  (if (and (map? a) (contains? a :vs-type) (not (handle-value? a)))
    (throw! "clojure.lang.ExceptionInfo"
            (str "cohost.bodies-client/unconvertible-argument: a VS shim instance of "
                 (get a :vs-type)
                 " cannot cross to the sister; only plain values and sister handles cross"))
    a))

(defn- unwrap-reply
  "Map a bodies reply to a program value, per S3 §3.4: a plain value
   returns as-is; a {:cohost/handle h :class c} reply wraps as a
   handle value; an {:error {:class :message}} reply rethrows — by
   the named class where VS models it, else as ExceptionInfo
   carrying {:class :message}."
  [reply]
  (cond
    (contains? reply :error)
    (let [e (get reply :error)]
      (throw! (get e :class) (get e :message)))
    (and (map? (get reply :value)) (contains? (get reply :value) :cohost/handle))
    (let [v (get reply :value)]
      {:vs-type (get v :class) :cohost/handle (get v :cohost/handle)})
    :else (get reply :value)))

(defn escalate!
  "One unshimmed member call, end to end: descriptor -> call-async
   to the sister's invoke service -> await (the pump serves this
   body's own inbox meanwhile; no pin is live at the pump point) ->
   unwrapped reply. `desc` is the S3 §4 descriptor map:
   {:op :invoke|:construct|:static|:field-get|:field-set
    :class <fqcn> :member <name> :receiver <handle map>
    :args [<values / handle maps>]}. Members outside the sister's
   named invoke set refuse BY NAME at the service boundary
   (cohost.teavm-sister/out-of-set:) and arrive here as the error
   reply that rethrows."
  [desc]
  (let [desc2 (assoc desc :args (mapv check-arg (get desc :args)))]
    (unwrap-reply
      (cohost.bodies/await
        (cohost.bodies/call-async sister-invoke-var [desc2] sister-body)))))

(defn eval-in-sister
  "The Tier-B marker target: a #?:clj-selected form, as source text,
   evaluated by the sister's booted cohost core (eval-str) over the
   same binding. The result crosses under the same representability
   rules as any reply."
  [form-str]
  (unwrap-reply
    (cohost.bodies/await
      (cohost.bodies/call-async sister-eval-var [form-str] sister-body))))

(defn release-handle!
  "Explicit release (SIS-2): the only way a handle dies before its
   body does."
  [hv]
  (escalate! {:op :release :receiver hv :args []}))
