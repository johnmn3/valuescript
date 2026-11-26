;; vs-test-timeout: 120
(ns attestation-branches-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.net.bytes :as bytes]
            [vs.aegis.header :as h]))

;; ExtCID v3 work A2, R-A2.4: for each of the ten branches of
;; the example app spec, a record attested with the HAS mask §3 gives it reads back exactly through
;; vs.aegis.header/header-ext. §3's "H" column, per objective:
;;   the named branches (C1: PRINCIPAL_COMMIT — the principal's commitment under the ACL's :commitFn; the roster is
;;     read from the rosters atom, a block, not a header field): post-message, create-poll, add-member, remove-member,
;;     post-announcement, private-message, audit-log, open-scratch-space → HAS_PRINCIPAL
;;   cast-vote, anonymous (C7 ballot: GROUP_ROOT = the issuer record's digest, PRINCIPAL_COMMIT = the token hash;
;;     C8 ring: GROUP_ROOT = the roster's digest, PRINCIPAL_COMMIT = the key image) → HAS_GROUP | HAS_PRINCIPAL
;;   scratch-post, a delegated session (C9: PRINCIPAL_COMMIT = the session commitment, EPOCH; the registry is the
;;     sessions atom, a block) → HAS_PRINCIPAL
;; HAS_EPOCH and HAS_SPEC_ID (EVALUATOR with it) are always set on a record. The 32-byte values stand for what
;; eve.aegis.claims returns (A6: :group-root, :principal-commit as 32 bytes); this test needs no evaluator.

(defn- fill [n b] (bytes/of-ints (repeat n b)))
(defn- hexb [b] (when (some? b) (bytes/hex b)))
(def spec-id (bytes/of-ints (range 100 (+ 100 h/EXTCID_SPEC_ID_SIZE))))
(def evaluator (bytes/of-ints (range 200 (+ 200 h/EXTCID_EVALUATOR_SIZE))))

;; [branch, the record it writes, has GROUP_ROOT?] — each record a fresh map built from its arguments
(defn- branches []
  [["post-message"       (hash-map :id "m1" :author "alice" :ts 101 :text "hi all")                false]
   ["create-poll"        (hash-map :id "p1" :author "alice" :ts 102 :question "lunch?" :options ["a" "b"]) false]
   ["cast-vote ballot"   (hash-map :poll "p1" :choice 0 :ts 103)                                      true]
   ["cast-vote ring"     (hash-map :poll "p1" :choice 1 :ts 104)                                      true]
   ["add-member"         (hash-map :member "bob" :role "member" :ts 105)                              false]
   ["remove-member"      (hash-map :member "bob" :ts 106)                                             false]
   ["post-announcement"  (hash-map :id "a1" :author "carol" :ts 107 :text "release")                  false]
   ["scratch-post"       (hash-map :id "s1" :space "sp1" :ts 108 :text "guest note")                  false]
   ["private-message"    (hash-map :id "pm1" :author "dave" :ts 109 :text "psst")                     false]
   ["audit-log"          (hash-map :id "l1" :author "erin" :ts 110 :action "quarantine")              false]
   ["open-scratch-space" (hash-map :id "sp1" :author "alice" :ts 111 :name "scratch")                 false]])

(def ^:private record-bits
  [h/EXTCID_F_EXT h/EXTCID_F_ATTESTED h/EXTCID_F_HAS_EPOCH h/EXTCID_F_HAS_SPEC_ID h/EXTCID_F_HAS_PREV
   h/EXTCID_F_HAS_GROUP h/EXTCID_F_HAS_PRINCIPAL])

(deftest each-branch-reads-back-exactly
  (doseq [[i [branch rec group?]] (map-indexed vector (branches))]
    (let [epoch (+ 40 i)
          g (when group? (fill h/EXTCID_GROUP_SIZE (+ 1 i)))
          p (fill h/EXTCID_PRINCIPAL_SIZE (+ 128 i))
          want-mask (reduce bit-or [h/EXTCID_F_EXT h/EXTCID_F_ATTESTED h/EXTCID_F_HAS_EPOCH h/EXTCID_F_HAS_SPEC_ID
                                    h/EXTCID_F_HAS_PRINCIPAL (if group? h/EXTCID_F_HAS_GROUP 0)])]
      (testing branch
        (is (= 0 (h/attest! rec {:epoch epoch :spec-id spec-id :evaluator evaluator
                                 :group-root g :principal-commit p})))
        (let [x (h/header-ext rec)]
          (is (= want-mask (bit-and (:flags x) (reduce bit-or record-bits))) "exactly the HAS mask, EXT, ATTESTED")
          (is (true? (:attested? x)))
          (is (= epoch (:epoch x)))
          (is (= (hexb spec-id) (hexb (:spec-id x))))
          (is (= (hexb evaluator) (hexb (:evaluator x))))
          (is (= (hexb g) (hexb (:group-root x))) "GROUP_ROOT, or nil when the branch has none")
          (is (= (hexb p) (hexb (:principal-commit x))))
          (is (nil? (:prev-root x)) "a record carries no PREV_ROOT"))
        (when-not group?
          (is (bytes/zero-at? (vs.core/rt-block-text (+ (vs.core/rt-addr rec) h/EXTCID_GROUP_OFF) h/EXTCID_GROUP_SIZE)
                              0 h/EXTCID_GROUP_SIZE)
              "an absent GROUP_ROOT is zero in the band (it is in the digest)"))
        (is (= 1 (h/seal-verify rec)))))))
