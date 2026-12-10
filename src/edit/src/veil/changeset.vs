(ns veil.changeset
  "Compact edit representation with OT support.

   Port of CodeMirror 6's ChangeDesc / ChangeSet.
   Sections are pairs [len, ins] stored in a flat vector.
   Supports composition, mapping (OT), inversion, and position mapping.

   Phase 1 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]))

;; ── Section encoding ───────────────────────────────────────────────
;;
;; Sections are a flat vector of int pairs: [len ins len ins ...]
;;   ins = -1 → retained (len chars pass through)
;;   ins =  0 → deletion (len chars removed)
;;   ins >  0 → replacement (len old chars → ins new chars)
;;   ins >  0, len = 0 → pure insertion (ins new chars)
;;
;; Adjacent sections of the same type merge automatically.

(defn- add-section
  "Append a section to the sections vector, merging with the last if possible."
  [sections len ins]
  (if (and (= 0 len) (<= ins 0))
    sections
    (let [n (count sections)]
      (if (>= n 2)
        (let [last-len (nth sections (- n 2))
              last-ins (nth sections (- n 1))]
          (cond
            ;; Both retained or both deleted — merge
            (and (<= ins 0) (= ins last-ins))
            (assoc sections (- n 2) (+ last-len len))
            ;; Both pure insertions — merge
            (and (= 0 len) (= 0 last-len))
            (assoc sections (- n 1) (+ last-ins ins))
            ;; Can't merge
            :else
            (conj sections len ins)))
        (conj sections len ins)))))

;; ── ChangeDesc (no inserted text) ──────────────────────────────────

(defn make-change-desc
  "Create a ChangeDesc from a sections vector."
  [sections]
  (let [old-len (loop [i 0 len 0]
                  (if (>= i (count sections))
                    len
                    (recur (+ i 2)
                           (+ len (nth sections i)))))
        new-len (loop [i 0 len 0]
                  (if (>= i (count sections))
                    len
                    (let [slen (nth sections i)
                          ins  (nth sections (+ i 1))]
                      (recur (+ i 2)
                             (+ len (if (> ins -1) ins slen))))))]
    {:type :change-desc
     :sections sections
     :old-length old-len
     :new-length new-len}))

;; ── ChangeSet (with inserted text) ─────────────────────────────────

(defn make-changeset
  "Create a ChangeSet from sections and inserted text vector."
  [sections inserted]
  (let [desc (make-change-desc sections)]
    (assoc desc
      :type :changeset
      :inserted (or inserted []))))

(defn empty-changeset
  "Identity changeset for a document of given length."
  [length]
  (make-changeset (if (> length 0) [length -1] []) []))

;; ── Section iterator helper ────────────────────────────────────────

(defn- make-iter
  "Create a mutable section iterator (atom-based)."
  [sections]
  (atom {:sections sections :idx 0 :off 0 :done false}))

(defn- iter-next!
  "Advance iterator by up to `len` characters. Returns [consumed-len, ins]."
  [iter len]
  (let [{:keys [sections idx off done]} @iter]
    (if (or done (>= idx (count sections)))
      (do (swap! iter assoc :done true)
          [0 -1])
      (let [sec-len (nth sections idx)
            sec-ins (nth sections (+ idx 1))
            avail   (- (if (> sec-ins -1) sec-len sec-len) off)
            take-n  (min len avail)]
        (if (= take-n avail)
          ;; Consumed entire section
          (do (swap! iter assoc :idx (+ idx 2) :off 0)
              [take-n sec-ins])
          ;; Partial consumption
          (do (swap! iter assoc :off (+ off take-n))
              [take-n (if (> sec-ins -1) -2 -1)]))))))  ;; -2 = partial of changed section

;; ── Position mapping ───────────────────────────────────────────────

(defn map-pos
  "Map a position through a change.
   assoc: -1 = before insertions, 1 = after insertions.
   Returns the new position."
  ([cs pos] (map-pos cs pos 1))
  ([cs pos assoc-dir]
   (let [sections (:sections cs)]
     (loop [i 0 pos-a 0 pos-b 0]
       (if (>= i (count sections))
         ;; Past end — position maps to new-length + overshoot
         (+ pos-b (- pos pos-a))
         (let [len (nth sections i)
               ins (nth sections (+ i 1))]
           (if (= ins -1)
             ;; Retained section
             (let [end-a (+ pos-a len)]
               (if (< pos end-a)
                 (+ pos-b (- pos pos-a))
                 (recur (+ i 2) end-a (+ pos-b len))))
             ;; Changed section (deletion/replacement/insertion)
             (let [end-a (+ pos-a len)
                   ins-len (max 0 ins)]
               (cond
                 ;; Position is before this section
                 (< pos pos-a)
                 (+ pos-b (- pos pos-a))
                 ;; Position is inside the deleted range
                 (<= pos end-a)
                 (if (and (= pos pos-a) (< assoc-dir 0))
                   pos-b
                   (+ pos-b ins-len))
                 ;; Position is after
                 :else
                 (recur (+ i 2) end-a (+ pos-b ins-len)))))))))))

;; ── Composition ────────────────────────────────────────────────────

(defn- consume-a-output
  "Consume `n` chars from A's output (doc1 perspective).
   a-pairs: pre-expanded A sections. ai: current pair index. a-off: offset within current pair.
   emit-retain: called with [doc0-chars] for A-retained chunks.
   emit-insert: called with [doc0-chars, doc1-chars, finished?] for A-changed chunks.
   Returns [new-ai, new-a-off]."
  [a-pairs ai a-off n out ins iia ins-a mode]
  ;; mode = :retain (B retains) or :delete (B deletes)
  (loop [remaining n, ai ai, a-off a-off, out out, ins ins, iia iia]
    (if (or (<= remaining 0) (>= ai (count a-pairs)))
      [ai a-off out ins iia]
      (let [ap     (nth a-pairs ai)
            avail  (- (:new ap) a-off)
            take-n (min remaining avail)
            done   (= take-n avail)]
        (if (= (:ins ap) -1)
          ;; A retained this chunk from doc0
          (recur (- remaining take-n)
                 (if done (inc ai) ai)
                 (if done 0 (+ a-off take-n))
                 (add-section out take-n (if (= mode :retain) -1 0))
                 ins iia)
          ;; A changed this chunk (inserted/replaced)
          (if (= mode :retain)
            ;; B retains A's insert → emit A's change in composed
            (recur (- remaining take-n)
                   (if done (inc ai) ai)
                   (if done 0 (+ a-off take-n))
                   (add-section out (if done (:old ap) 0) take-n)
                   (if (and done (< iia (count ins-a)))
                     (conj ins (nth ins-a iia))
                     ins)
                   (if done (inc iia) iia))
            ;; B deletes A's insert → A's old deletion stands, A's insert dropped
            (recur (- remaining take-n)
                   (if done (inc ai) ai)
                   (if done 0 (+ a-off take-n))
                   (if (and done (pos? (:old ap)))
                     (add-section out (:old ap) 0)
                     out)
                   ins
                   (if done (inc iia) iia))))))))

(defn compose
  "Compose two sequential changesets: A then B.
   A maps doc0→doc1, B maps doc1→doc2. Result maps doc0→doc2."
  [a b]
  (let [sa (:sections a) sb (:sections b)
        ins-a (:inserted a) ins-b (:inserted b)
        ;; Pre-expand A sections into pairs of {:old :new :ins}
        a-pairs (loop [i 0 pairs []]
                  (if (>= i (count sa))
                    pairs
                    (let [len (nth sa i) ins-v (nth sa (+ i 1))]
                      (recur (+ i 2)
                             (conj pairs {:old len
                                          :new (if (= ins-v -1) len (max 0 ins-v))
                                          :ins ins-v})))))]
    ;; Walk B sections, consuming A's output for each
    (loop [bi 0 ai 0 a-off 0 out [] ins-out [] iia 0 iib 0]
      (if (>= bi (count sb))
        ;; Drain remaining A pairs
        (loop [ai ai a-off a-off out out ins-out ins-out iia iia]
          (if (>= ai (count a-pairs))
            (make-changeset out ins-out)
            (let [ap (nth a-pairs ai)]
              (if (= (:ins ap) -1)
                (recur (inc ai) 0 (add-section out (- (:new ap) a-off) -1) ins-out iia)
                (recur (inc ai) 0
                       (add-section out (:old ap) (max 0 (:ins ap)))
                       (if (and (pos? (:ins ap)) (< iia (count ins-a)))
                         (conj ins-out (nth ins-a iia))
                         ins-out)
                       (if (pos? (:ins ap)) (inc iia) iia))))))
        (let [b-len (nth sb bi)
              b-ins (nth sb (+ bi 1))]
          (if (= b-ins -1)
            ;; B retains b-len chars from doc1 → consume from A
            (let [[ai' a-off' out' ins-out' iia']
                  (consume-a-output a-pairs ai a-off b-len out ins-out iia ins-a :retain)]
              (recur (+ bi 2) ai' a-off' out' ins-out' iia' iib))
            ;; B changes b-len chars from doc1 → consume + emit B's insertion
            (let [[ai' a-off' out' ins-out' iia']
                  (consume-a-output a-pairs ai a-off b-len out ins-out iia ins-a :delete)
                  out'' (if (pos? b-ins) (add-section out' 0 b-ins) out')
                  ins-out'' (if (and (pos? b-ins) (< iib (count ins-b)))
                              (conj ins-out' (nth ins-b iib))
                              ins-out')
                  iib' (if (pos? b-ins) (inc iib) iib)]
              (recur (+ bi 2) ai' a-off' out'' ins-out'' iia' iib'))))))))


;; ── OT Mapping ─────────────────────────────────────────────────────

(defn cs-map
  "Map changeset A over concurrent changeset B (both from same doc).
   If before? is true, A's changes are ordered before B's at same position."
  ([a b] (cs-map a b false))
  ([a b before?]
   (let [sec-a (:sections a)
         sec-b (:sections b)
         ins-a (:inserted a)]
     (loop [ia 0 ib 0 off-a 0 off-b 0
            out-sec [] out-ins [] ins-idx 0]
       (let [done-a (>= ia (count sec-a))
             done-b (>= ib (count sec-b))]
         (if (and done-a done-b)
           (make-changeset out-sec out-ins)
           (cond
             ;; A has a pure insertion — emit it, skip over in B's coordinate space
             (and (not done-a)
                  (= 0 (nth sec-a ia))
                  (> (nth sec-a (+ ia 1)) 0))
             (let [ins-val (nth sec-a (+ ia 1))]
               (recur (+ ia 2) ib off-a off-b
                      (add-section out-sec 0 ins-val)
                      (if (< ins-idx (count ins-a))
                        (conj out-ins (nth ins-a ins-idx))
                        out-ins)
                      (inc ins-idx)))

             ;; B has a pure insertion — A must skip over it (retain)
             (and (not done-b)
                  (= 0 (nth sec-b ib))
                  (> (nth sec-b (+ ib 1)) 0))
             (let [ins-val (nth sec-b (+ ib 1))]
               (recur ia (+ ib 2) off-a off-b
                      (add-section out-sec ins-val -1)
                      out-ins ins-idx))

             ;; Both have non-insertion sections — consume in parallel
             (and (not done-a) (not done-b))
             (let [len-a   (nth sec-a ia)
                   ins-a-v (nth sec-a (+ ia 1))
                   len-b   (nth sec-b ib)
                   ins-b-v (nth sec-b (+ ib 1))
                   avail-a (- len-a off-a)
                   avail-b (- len-b off-b)
                   take-n  (min avail-a avail-b)
                   adv-a   (= take-n avail-a)
                   adv-b   (= take-n avail-b)]
               (cond
                 ;; A retains, B retains → retain
                 (and (= ins-a-v -1) (= ins-b-v -1))
                 (recur (if adv-a (+ ia 2) ia) (if adv-b (+ ib 2) ib)
                        (if adv-a 0 (+ off-a take-n)) (if adv-b 0 (+ off-b take-n))
                        (add-section out-sec take-n -1) out-ins ins-idx)

                 ;; A modifies, B retains → A's change passes through
                 (and (not= ins-a-v -1) (= ins-b-v -1))
                 (recur (if adv-a (+ ia 2) ia) (if adv-b (+ ib 2) ib)
                        (if adv-a 0 (+ off-a take-n)) (if adv-b 0 (+ off-b take-n))
                        (add-section out-sec take-n (if adv-a ins-a-v -2))
                        (if (and adv-a (> ins-a-v 0) (< ins-idx (count ins-a)))
                          (conj out-ins (nth ins-a ins-idx))
                          out-ins)
                        (if adv-a (inc ins-idx) ins-idx))

                 ;; A retains, B modifies → skip B's old content, retain B's new
                 (and (= ins-a-v -1) (not= ins-b-v -1))
                 (let [b-ins (if (and adv-b (> ins-b-v 0)) ins-b-v 0)]
                   (recur (if adv-a (+ ia 2) ia) (if adv-b (+ ib 2) ib)
                          (if adv-a 0 (+ off-a take-n)) (if adv-b 0 (+ off-b take-n))
                          (if (pos? b-ins)
                            (add-section out-sec b-ins -1)
                            out-sec)
                          out-ins ins-idx))

                 ;; Both modify same region → A's change is dropped (B wins)
                 :else
                 (let [b-ins (if (and adv-b (> ins-b-v 0)) ins-b-v 0)]
                   (recur (if adv-a (+ ia 2) ia) (if adv-b (+ ib 2) ib)
                          (if adv-a 0 (+ off-a take-n)) (if adv-b 0 (+ off-b take-n))
                          (if (pos? b-ins)
                            (add-section out-sec b-ins -1)
                            out-sec)
                          out-ins (if adv-a (inc ins-idx) ins-idx)))))

             ;; Only A remains
             (not done-a)
             (let [len-a   (nth sec-a ia)
                   ins-a-v (nth sec-a (+ ia 1))]
               (recur (+ ia 2) ib 0 off-b
                      (add-section out-sec len-a ins-a-v)
                      (if (and (> ins-a-v 0) (< ins-idx (count ins-a)))
                        (conj out-ins (nth ins-a ins-idx))
                        out-ins)
                      (if (> ins-a-v 0) (inc ins-idx) ins-idx)))

             ;; Only B remains — skip
             :else
             (make-changeset out-sec out-ins))))))))

;; ── Inversion ──────────────────────────────────────────────────────

(defn invert
  "Produce the inverse changeset (for undo). Requires the original document."
  [cs doc]
  (let [sections (:sections cs)
        inserted (:inserted cs)]
    (loop [i 0 pos 0 out-sec [] out-ins [] ins-idx 0]
      (if (>= i (count sections))
        (make-changeset out-sec out-ins)
        (let [len (nth sections i)
              ins (nth sections (+ i 1))]
          (cond
            ;; Retained → retain
            (= ins -1)
            (recur (+ i 2) (+ pos len)
                   (add-section out-sec len -1) out-ins ins-idx)
            ;; Changed → swap: old deletion becomes insertion, old insertion becomes deletion
            :else
            (let [del-text (when (pos? len)
                            (t/text-from-string (t/text-slice doc pos (+ pos len))))
                  ins-len  (max 0 ins)]
              (recur (+ i 2) (+ pos len)
                     (add-section out-sec ins-len len)
                     (if (pos? len) (conj out-ins del-text) out-ins)
                     (if (pos? ins) (inc ins-idx) ins-idx)))))))))

;; ── Application ────────────────────────────────────────────────────

(defn apply-changeset
  "Apply a changeset to a document. Returns new document."
  [cs doc]
  (let [sections (:sections cs)
        inserted (:inserted cs)]
    (loop [i 0 pos 0 parts [] ins-idx 0]
      (if (>= i (count sections))
        ;; Assemble result
        (if (empty? parts)
          (t/text-of [""])
          (reduce (fn [acc part]
                    (t/text-replace acc (t/text-length acc) (t/text-length acc) part))
                  (first parts)
                  (subvec parts 1)))
        (let [len (nth sections i)
              ins (nth sections (+ i 1))]
          (cond
            ;; Retained — copy from doc
            (= ins -1)
            (recur (+ i 2) (+ pos len)
                   (conj parts (t/text-from-string (t/text-slice doc pos (+ pos len))))
                   ins-idx)
            ;; Changed — skip old, insert new
            :else
            (let [ins-text (if (and (pos? ins) (< ins-idx (count inserted)))
                            (nth inserted ins-idx)
                            (t/text-of [""]))
                  new-idx  (if (pos? ins) (inc ins-idx) ins-idx)]
              (recur (+ i 2) (+ pos len)
                     (if (pos? ins) (conj parts ins-text) parts)
                     new-idx))))))))

;; ── Convenience constructors ───────────────────────────────────────

(defn changeset-of
  "Create a changeset from explicit sections and inserted text.
   sections: vector of [len ins] pairs (flat).
   inserted: vector of text strings for each insertion."
  [sections inserted]
  (make-changeset
    sections
    (mapv t/text-from-string inserted)))

(defn simple-change
  "Create a changeset for a single edit on a document of given length.
   from/to: range to replace. text: string to insert."
  [doc-length from to text]
  (let [ins-text (t/text-from-string text)
        ins-len  (t/text-length ins-text)
        sec (-> []
                (#(if (pos? from) (add-section % from -1) %))
                (#(add-section % (- to from) ins-len))
                (#(let [after (- doc-length to)]
                    (if (pos? after) (add-section % after -1) %))))]
    (make-changeset sec (if (pos? ins-len) [ins-text] []))))
