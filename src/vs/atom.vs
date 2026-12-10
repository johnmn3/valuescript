(ns vs.atom
  "vs.atom — atoms, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L2, U2):
     eve.atom's — persistent atoms over slab memory, one implementation on every host: (atom …), domains
     (persistent-atom-domain, join-atom-domain, lookup-or-create-mmap-atom!), reads under an epoch ($*, with-read-epoch),
     watches, validators, the worker registry and the retire queue;
     at — an ordinary atom from its LOCATION, the data a peer holds to reach it ({:rung :net …} a broker-rooted atom,
     eve.net.atom's NetAtom; {:rung :disk|:window …} eve.atom's persistent atom);
     and what vs.eve-disk offered — VS's own participant in eve's cross-process disk atoms (join!, named-atom, new-atom,
     value, update!, edit!, the e-* path edits …), served by vs.base.atom.
   close! closes either: a vs.base.atom domain (a map with :slot) through the base, anything else through eve.atom.
   A program names vs.atom, never eve.atom, eve.net.atom or vs.base.atom."
  (:refer-clojure :exclude [init-domain-root! register-view-read! register-deref-deliver! register-notify-listener! watch-add watch-remove validator-check! fire-watches! IEveAtom IEveAtomDomain persistent? eve->clj same? set-region-off! $* set-foreign-policy! read-pinned add-watch* remove-watch* get-watches set-validator* get-validator compare-and-set!* SharedAtom domain-lookup MEM-BUDGET-DESKTOP MEM-BUDGET-BROWSER MEM-BUDGET-WORKERD persistent-atom-domain applied-request-seq join-atom-domain close-atom-domain! close! sync! lookup-or-create-mmap-atom! registered-name meta-atom version seal persistent-atom atom atom-sio shared-atom? global-domain atom-domain register-worker! unregister-worker! update-heartbeat! check-worker-liveness get-current-epoch increment-epoch! begin-read! end-read-epoch! with-read-epoch get-min-active-epoch retire-block! try-free-retired! sweep-retired-blocks! mark-stale-workers! imul murmur3 mask-hash node-bit eve-bytes eve-value key-hash read-coll join! e-get-in e-assoc-in e-update-in e-dissoc-in slot-capacity named-atom new-atom atom-handle? atom-block-words atom-count atom-refs-counted? value get-in* update! reset-value! edit! update-in! assoc-in! dissoc-in! at release!])
  (:require [eve.atom :as e]
            [eve.net.atom :as net]
            [eve.net.platform :as platform]
            [vs.base.net.tree :as tree]
            [vs.base.atom :as b]))

;; eve.atom
(def init-domain-root! e/init-domain-root!)
(def register-view-read! e/register-view-read!)
(def register-deref-deliver! e/register-deref-deliver!)
(def register-notify-listener! e/register-notify-listener!)
(def watch-add e/watch-add)
(def watch-remove e/watch-remove)
(def validator-check! e/validator-check!)
(def fire-watches! e/fire-watches!)
(def IEveAtom e/IEveAtom)
(def IEveAtomDomain e/IEveAtomDomain)
(def persistent? e/persistent?)
(def eve->clj e/eve->clj)
(def same? e/same?)
(def set-region-off! e/set-region-off!)
(def $* e/$*)
(def set-foreign-policy! e/set-foreign-policy!)
(def read-pinned e/read-pinned)
(def add-watch* e/add-watch*)
(def remove-watch* e/remove-watch*)
(def get-watches e/get-watches)
(def set-validator* e/set-validator*)
(def get-validator e/get-validator)
(def compare-and-set!* e/compare-and-set!*)
(def SharedAtom e/SharedAtom)
(def domain-lookup e/domain-lookup)
(def MEM-BUDGET-DESKTOP e/MEM-BUDGET-DESKTOP)
(def MEM-BUDGET-BROWSER e/MEM-BUDGET-BROWSER)
(def MEM-BUDGET-WORKERD e/MEM-BUDGET-WORKERD)
(def persistent-atom-domain e/persistent-atom-domain)
(def applied-request-seq e/applied-request-seq)
(def join-atom-domain e/join-atom-domain)
(def close-atom-domain! e/close-atom-domain!)
(def sync! e/sync!)
(def lookup-or-create-mmap-atom! e/lookup-or-create-mmap-atom!)
(def registered-name e/registered-name)
(def meta-atom e/meta-atom)
(def version e/version)
(def seal e/seal)
(def persistent-atom e/persistent-atom)
(def atom e/atom)
(def atom-sio e/atom-sio)
(def shared-atom? e/shared-atom?)
(def global-domain e/global-domain)
(def atom-domain e/atom-domain)
(def register-worker! e/register-worker!)
(def unregister-worker! e/unregister-worker!)
(def update-heartbeat! e/update-heartbeat!)
(def check-worker-liveness e/check-worker-liveness)
(def get-current-epoch e/get-current-epoch)
(def increment-epoch! e/increment-epoch!)
(def begin-read! e/begin-read!)
(def end-read-epoch! e/end-read-epoch!)
(def with-read-epoch e/with-read-epoch)
(def get-min-active-epoch e/get-min-active-epoch)
(def retire-block! e/retire-block!)
(def try-free-retired! e/try-free-retired!)
(def sweep-retired-blocks! e/sweep-retired-blocks!)
(def mark-stale-workers! e/mark-stale-workers!)


(defn release!
  "drops a broker-rooted atom's reader lease (eve.net.atom/release!); nil for any other atom"
  [a]
  (try (net/release! a) (catch :default _ nil)))   ; a NetAtom's lease; any other atom has none to drop

;; a broker-rooted atom's writes. clojure.core's reset! / swap! take the kernel's atoms only (core.vs -atom-check!:
;; "reset!: not an atom" for an eve NetAtom, whose IAtom they do not dispatch to — MEASURED 2026-12-04, the mirror's
;; zulip_ingest.vs); these call eve.net.atom's own, the broker's CAS with its retries
(defn net-reset!
  "sets broker-rooted atom `a` (vs.atom/at's :net rung) to v: eve.net.atom/reset!, the broker's CAS. Answers v"
  [a v]
  (net/reset! a v))

(defn net-swap!
  "the value after (apply f value args), committed on broker-rooted atom `a`: eve.net.atom/swap!"
  [a f & args]
  (apply net/swap! a f args))

(defn net-on-push!
  "hydrates broker-rooted atom `a` from a watch push (the broker's frame, its \"skeleton_blob\" the writer's branch
   blocks, WIRE.md §6): the skeleton's blocks adopted ahead of use. The skeleton keys"
  [a msg]
  (net/on-push! a msg))

(defn net-last-swap
  "{:branch :retired :blobs :reclaimed} of broker-rooted atom `a`'s last committed write (eve.net.atom/last-swap)"
  [a]
  (net/last-swap a))

(defn block-stats
  "{:faults :adopted :batches} of the slab's block tier (vs.base.net.tree): by-content faults served, blocks adopted,
   fetch rounds"
  []
  (tree/stats))

(defn net-root-key
  "the root key broker-rooted atom `a` last read or wrote (its handle's state), nil before either"
  [a]
  (get (deref (.-state a)) :root-key))

(defn net-root-header
  "the own header (256 bytes, eve.net.bytes ints) of block-root atom `a`'s root as it last read or wrote it — the region
   of its stamped root blob (eve.net.atom/root-header) — nil for an unstamped root or none yet"
  [a]
  (net/root-header a))

;; close!: a vs.base.atom domain or an eve atom
(defn close! [x] (if (and (map? x) (contains? x :slot)) (b/close! x) (e/close! x)))

;; what vs.eve-disk offered, through vs.base.atom
(defn imul [a b] (b/imul a b))
(defn murmur3 [a n] (b/murmur3 a n))
(defn mask-hash [kh shift] (b/mask-hash kh shift))
(defn node-bit [dbm nbm kh shift] (b/node-bit dbm nbm kh shift))
(defn eve-bytes [v] (b/eve-bytes v))
(defn eve-value [bs] (b/eve-value bs))
(defn key-hash [k] (b/key-hash k))
(defn read-coll [d so] (b/read-coll d so))
(defn join! [base] (b/join! base))
(defn e-get-in [e path] (b/e-get-in e path))
(defn e-assoc-in [e path v] (b/e-assoc-in e path v))
(defn e-update-in [e path f & args] (apply b/e-update-in e path f args))
(defn e-dissoc-in [e path] (b/e-dissoc-in e path))
(defn slot-capacity [d] (b/slot-capacity d))
(defn named-atom [d kw] (b/named-atom d kw))
(defn new-atom [d v] (b/new-atom d v))
(defn atom-handle? [v] (b/atom-handle? v))
(defn atom-block-words [a] (b/atom-block-words a))
(defn atom-count [a] (b/atom-count a))
(defn atom-refs-counted? [a] (b/atom-refs-counted? a))
(defn value [a] (b/value a))
(defn get-in* [a path] (b/get-in* a path))
(defn update! [a f & args] (apply b/update! a f args))
(defn reset-value! [a v] (b/reset-value! a v))
(defn edit! [a f] (b/edit! a f))
(defn update-in! [a path f & args] (apply b/update-in! a path f args))
(defn assoc-in! [a path v] (b/assoc-in! a path v))
(defn dissoc-in! [a path] (b/dissoc-in! a path))

;; the location
(defn at
  "the atom `loc` names: {:rung :net :endpoint :domain-id :name :api-key [:gak] [:root :block] [:claim f] [:stamp f]
   [:platform p]} or {:rung :disk|:window :domain path :name n [:init v]}. :platform (eve.net.platform's {:request
   :sleep :now-ms :seed}) stands in for the host's own — a test's broker and store in process. :root :block makes the
   value ONE tree whose root key is the root block's reference (eve.net.atom's BLOCK ROOT); :claim is its CAS hook —
   (f ctx) → the bytes the cas-root carries as `aegis`, ctx naming the swap's graft and its region opening; :stamp
   answers the new root's own header (256 bytes), carried as a region of the root blob (a STAMPED ROOT,
   eve.net.route)."
  [loc]
  (case (:rung loc)
    :net (let [cfg (cond-> {:endpoint (:endpoint loc) :domain-id (:domain-id loc) :atom-id (:name loc)
                            :api-key (:api-key loc)}
                     (:gak loc) (assoc :gak (:gak loc))
                     (:root loc) (assoc :root (:root loc))
                     (:claim loc) (assoc :claim (:claim loc))
                     (:stamp loc) (assoc :stamp (:stamp loc)))]
           ;; the atom's collections are the kernel's own, read block by block through the slab's block tier
           ;; (vs.base.net.tree): the network tier is eve's disk tier with the store as the disk
           (let [p (or (:platform loc) (platform/platform))]
             (net/remote-atom cfg (assoc p :tree (tree/tree p)))))
    (:disk :window) (e/lookup-or-create-mmap-atom! (e/persistent-atom-domain (:domain loc)) (:name loc) (:init loc))
    (throw (ex-info (str "vs.atom/at: no rung " (pr-str (:rung loc)) " (:net, :disk or :window)") {:loc loc}))))
