(ns vs.uuid
  "vs.uuid — eve's eve.uuid, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1): eve's own implementation, every public name of eve.uuid under a vs.* name (its macros expand into eve's own). A program names this namespace, never eve.uuid."
  (:refer-clojure :exclude [from-string to-words from-longs most-significant-bits least-significant-bits random-uuid squuid squuid-time-millis])
  (:require [eve.uuid :as e]
            [vs.host :as host]))

(def from-string e/from-string)
(def to-words e/to-words)
(def from-longs e/from-longs)
(def most-significant-bits e/most-significant-bits)
(def least-significant-bits e/least-significant-bits)
(def random-uuid e/random-uuid)
(def squuid e/squuid)
(def squuid-time-millis e/squuid-time-millis)


;; v4 (atom.broker G4, 2026-12-08: the broker's ids and magic-link tokens called vs.uuid/v4 and nothing defined it): a
;; random UUID from the host's CSPRNG (vs.host/random-hex, family `random`) — eve's random-uuid draws from core.vs's
;; xorshift over a clock seed, which is not cryptographically strong, and a magic-link token must not be guessable.

(defn v4-of-hex
  "the RFC 9562 §5.4 version-4 UUID text of 32 hex digits h: the version nibble set to 4, the variant bits to 10"
  [h]
  (let [nib (fn [i] (let [c (.charCodeAt h i)] (cond (<= c 57) (- c 48) (<= c 70) (- c 55) :else (- c 87))))
        hx "0123456789abcdef"
        d (fn [v] (.substring hx v (inc v)))
        digit (fn [i] (cond (= i 12) "4"
                            (= i 16) (d (bit-or 8 (bit-and (nib i) 3)))
                            :else (d (nib i))))]
    (apply str (map (fn [i] (str (when (contains? #{8 12 16 20} i) "-") (digit i))) (range 32)))))

(defn v4 "a random (version-4) UUID as text, from the host's CSPRNG" [] (v4-of-hex (host/random-hex 16)))
