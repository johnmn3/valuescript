(ns cohost.vs-legs
  "The VS-side leg table (Phase 3, VS-1; S3 §2.1) — the VS-primary
   mirror of bin/cohost's clj-providers + clj-leg. The external
   tables point the other way (a JVM body reaching for a :clj
   provider); this one is VS's own: VS is primary at all times,
   and a leg names a SISTER body VS may call for the reader keys
   it does not serve itself.

   Home: beside the VS bodies port (S3 §2.1 leaves the filename
   to that landing; the port does not exist yet, so this table
   lands first at src/cohost/vs_legs.vs and the port joins it
   here). Read by the loader's Tier-B route hook (VS-2) and by
   the interop escalation (VS-3); written by resolve-leg!.

   The :load field is the lazy marker Phase 4 coordinates on:
   :lazy means available-but-unloaded — the entry names a body
   VS may instantiate on first use; :eager means resident from
   boot. This namespace names the field and its values only;
   instantiate-on-first-call and the state transitions are
   Phase 4's machinery, and the unloaded state is invisible to
   programs (a routed call queues on the same ticket the await
   already returns).")

;; ── the table ────────────────────────────────────────────────────

(def leg-providers
  "Reader key -> {:body <mailbox key> :load :eager|:lazy}.
   Today: one key, one sister. Later keys (:lpy, :lg sisters)
   register into the same table via register-leg!."
  (atom {:clj {:body :teavm :load :lazy}}))

(def leg-resolution
  "The last resolution, the clj-leg atom's mirror:
   {:key … :body … :load …}. Written by resolve-leg!."
  (atom nil))

;; ── the topology constants the table is read against ────────────

(def peer-set
  "The mailbox peer set VS opens its bodies atoms with (§4d.2):
   every body in the set opens the same atom names, inbox per
   body at cohost.bodies/inbox-<key>. The sister opens with the
   same set; its key is :teavm, matching its adapter's :name."
  [:vs :teavm])

(def sister-key
  "The TeaVM sister's mailbox key in peer-set."
  :teavm)

(def sister-service-var
  "The sister's invoke-member service var (SIS-1): the one var
   the escalation posts descriptors to, as {:var … :args [desc]}."
  'cohost.teavm-sister/invoke-member)

;; ── resolution ───────────────────────────────────────────────────

(defn register-leg!
  "Register (or replace) the provider for a reader key:
   (register-leg! :lpy {:body :lpy :load :lazy})."
  [key entry]
  (swap! leg-providers assoc key entry))

(defn resolve-leg!
  "Resolve a reader key to its leg: {:key k :body b :load l},
   recorded in leg-resolution and returned.

   THE FALLOUGH RULING (written here because the external
   resolver's silent fallthrough is the defect this table
   exists to not repeat): a key with no entry is THE PRIMARY'S
   OWN — {:body :vs :load :resident} — VS serves it itself and
   no sister wakes. That is a ruling, not silence: in an
   UNMARKED file an unowned key is ordinary VS code; in a
   MARKED (Tier-B) file a key nobody owns is a load error,
   named by the route hook at read time (VS-2), never a quiet
   fallthrough onto or past a sister."
  [key]
  (let [e (get (deref leg-providers) key)
        r (if e
            {:key key :body (:body e) :load (:load e)}
            {:key key :body :vs :load :resident})]
    (reset! leg-resolution r)
    r))
