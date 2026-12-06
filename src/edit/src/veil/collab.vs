(ns veil.collab
  "Collaboration — multi-user editing via atom protocol.

   The atom IS the collaboration layer. Two users editing the same
   file use swap! with CAS retry. The coordinator DO orders writes.
   ChangeSet.map (OT) rebases concurrent changes.

   Phase 18 of the Veil code editor." {:vs/lang true}
  (:require [veil.changeset :as cs]))

;; ── Collab state ───────────────────────────────────────────────────

(defn make-collab-state
  "Create collaboration state for a document.
   version: initial server version number."
  [version]
  {:type :collab-state
   :version version
   :unconfirmed []})  ;; changes sent but not yet confirmed by server

(defn collab-version [cs] (:version cs))

;; ── Local changes ──────────────────────────────────────────────────

(defn send-changes
  "Record a local change to send to the server.
   Returns new collab state."
  [collab-state changes]
  (assoc collab-state
    :unconfirmed (conj (:unconfirmed collab-state) changes)))

(defn sendable-updates
  "Get unconfirmed changes ready to send."
  [collab-state]
  (:unconfirmed collab-state))

;; ── Receive remote changes ─────────────────────────────────────────

(defn receive-updates
  "Apply remote changes from the server.
   remote-changes: vector of ChangeSet values from other clients.
   Returns {:collab new-state :changes rebased-remote-changes}."
  [collab-state remote-changes]
  (let [unconf (:unconfirmed collab-state)
        ;; Rebase our unconfirmed changes over the remote changes
        ;; For each remote change, map our unconfirmed over it
        rebased-result
        (loop [ri 0 unconf unconf rebased-remote []]
          (if (>= ri (count remote-changes))
            {:unconf unconf :remote rebased-remote}
            (let [remote (nth remote-changes ri)
                  ;; Map each unconfirmed change over this remote change
                  mapped-unconf
                  (loop [ui 0 result []]
                    (if (>= ui (count unconf))
                      result
                      (let [local (nth unconf ui)
                            mapped (cs/cs-map local remote)]
                        (recur (inc ui) (conj result mapped)))))
                  ;; Map the remote change over all unconfirmed
                  mapped-remote
                  (loop [ui 0 current-remote remote]
                    (if (>= ui (count unconf))
                      current-remote
                      (recur (inc ui)
                             (cs/cs-map current-remote (nth unconf ui) true))))]
              (recur (inc ri) mapped-unconf (conj rebased-remote mapped-remote)))))]
    {:collab (assoc collab-state
               :version (+ (:version collab-state) (count remote-changes))
               :unconfirmed (:unconf rebased-result))
     :changes (:remote rebased-result)}))

(defn confirm-updates
  "Server confirmed our changes. Remove from unconfirmed.
   n: number of changes confirmed."
  [collab-state n]
  (assoc collab-state
    :version (+ (:version collab-state) n)
    :unconfirmed (subvec (:unconfirmed collab-state)
                         (min n (count (:unconfirmed collab-state))))))
