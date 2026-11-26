(ns vs.atom
  "vs.atom — an ordinary atom from its LOCATION, the data a peer holds to reach it (INSPECT-SIMULATOR-PLAN U2):

     (def a (vs.atom/at {:rung :net :endpoint \"http://127.0.0.1:9988\" :domain-id \"d1\" :name \"app/state\"
                         :api-key k}))
     @a  (swap! a update :n inc)                 ; the core's own calls

   :net — the atom's root at a broker: eve.net.atom's NetAtom (IDeref / IAtom over the broker's deref, presigned
          blocks and CAS; a 409 backs off and retries). Its value is a map (the broker's snapshot of top-level entries).
   :disk / :window — a named atom of an eve domain at :domain (a path): eve.atom's persistent atom.

   The location travels as data, so the app, a thread runtime and the browser thread holding one map swap! one atom
   the same way. There is no remote-atom API: what a program names is the location and the core's atom fns. A face:
   eve's implementations (eve.net.atom, eve.atom), reached through a vs.* name."
  (:require [eve.net.atom :as net]
            [eve.atom :as ea]))

(defn at
  "the atom `loc` names: {:rung :net :endpoint :domain-id :name :api-key [:gak]} or {:rung :disk|:window :domain path
   :name n [:init v]}"
  [loc]
  (case (:rung loc)
    :net (net/remote-atom (cond-> {:endpoint (:endpoint loc) :domain-id (:domain-id loc) :atom-id (:name loc)
                                   :api-key (:api-key loc)}
                            (:gak loc) (assoc :gak (:gak loc))))
    (:disk :window) (ea/lookup-or-create-mmap-atom! (ea/persistent-atom-domain (:domain loc)) (:name loc) (:init loc))
    (throw (ex-info (str "vs.atom/at: no rung " (pr-str (:rung loc)) " (:net, :disk or :window)") {:loc loc}))))
