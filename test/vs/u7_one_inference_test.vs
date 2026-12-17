;; vs-test-timeout: 120
(ns u7-one-inference-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §3 step 6, fix 2): with inference on, a minting session infers a
   definition once. Its record certificate's core is typed by the frames its root's own inference leaves
   (ty-infer-root!, then cost-pending-flush!), not by a second inference (cost-typed-core, which inferred the root again
   and put the session env back). The fixture is one small definition of a user namespace, analyzed as ty-infer-src
   analyzes a form. Pinned: the root inference's core equals cost-typed-core's up to the names of its type variables,
   and is typed, and the two cores' certificate rows are equal exactly; the flush notes the certificate rows of each
   pending definition the root defines, and drops a pending name it does not.
   MEASURED 2026-12-15 on #16's pair: the two cores differ only in their type variables' numbers (t100020 against
   t100046: each inference draws fresh ones). cir-of reads a type only through vec-type?, num-type? and non-num-type?,
   and all three read every t<n> alike, so the number never reaches a certificate.

   Green on the probe pair pmt5 (ts/unit-7 8b9dca7a614), 10 passed (2026-12-16). On pmt4 it passed 10/0 alone, twice
   (24 s, 21 s), and walled once at its 120 s bound in a cold run beside the other u7 files."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]
            [vs.cost.infer :as infer]
            [clojure.string :as str]))

(def ns-src "(ns u7-once)")
(def def-src "(defn addk [k n] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s k)) s)))")

(defn- analyzed []   ;; [root nsc def-node qualified]: the definition analyzed in its namespace, as ty-infer-src does
  (let [nsc (vs.analyzer-scope/parse-ns-form (vs.reader/read-string ns-src nil))
        root (an/vs-analyze (vs.reader/read-string def-src nil) (vs.analyzer-scope/sc-new) nsc nil)
        d (first (an/ty-root-defs root []))]
    [root nsc d (an/ty-qualify (.-name d) nsc)]))

;; a type variable is "t" and digits (the analyzer's fresh names); renamed: each one renamed a0, a1, … in order of
;; first appearance, so two inferences' cores compare by their shape
(defn- digits? [s] (loop [i 0] (cond (= i (count s)) true (str/includes? "0123456789" (subs s i (inc i))) (recur (inc i)) :else false)))
(defn- tvar? [x] (and (string? x) (< 1 (count x)) (= "t" (subs x 0 1)) (digits? (subs x 1))))
(defn- canon [st x]   ;; [x' st']
  (cond (tvar? x) (let [y (get (:m st) x)]
                    (if y [y st] (let [y2 (str "a" (:n st))] [y2 {:m (assoc (:m st) x y2) :n (inc (:n st))}])))
        (vector? x) (reduce (fn [acc e] (let [r (canon (nth acc 1) e)] [(conj (nth acc 0) (nth r 0)) (nth r 1)])) [[] st] x)
        :else [x st]))
(defn- renamed [x] (first (canon {:m {} :n 0} x)))

(defn- with-env-kept [f]   ;; f's value, the session env put back as it was
  (let [env0 @an/ty-env ord0 @an/ty-order fr0 @an/ty-frames]
    (try (f) (finally (reset! an/ty-env env0) (reset! an/ty-order ord0) (reset! an/ty-frames fr0)))))

(deftest the-root-inference-types-the-core-as-cost-typed-core-did
  (with-env-kept
    (fn []
      (let [[root nsc d q] (analyzed)
            before (an/cost-typed-core q d (.-init d) nsc)   ;; the second inference fix 2 removed
            _ (an/ty-infer-root-now! root nsc)              ;; the root's own, as ty-infer-root! runs it after stage 2
            after (an/cost-core-of q (.-init d))]
        (is (= "u7-once/addk" q))
        (is (= :defn (first before)) (pr-str before))
        (is (= (renamed before) (renamed after)) (pr-str [before after]))
        (is (every? string? (map (fn [p] (nth p 2)) (nth before 2))) (str "untyped parameters: " (pr-str (nth before 2))))
        (let [rows (fn [core] (infer/cert-rows q (infer/record-certificate q core)))]
          (is (seq (rows after)))
          (is (= (rows before) (rows after)) (pr-str [(rows before) (rows after)])))))))

(deftest a-pending-definition-is-noted-after-its-root-s-inference
  (with-env-kept
    (fn []
      (let [[root nsc d q] (analyzed)
            init (.-init d)
            rows0 @an/cost-cert-rows
            pend0 @an/cost-pending
            _ (reset! an/cost-pending [[q init] ["u7-once/not-this-root" init]])
            _ (an/ty-infer-root-now! root nsc)
            _ (an/cost-pending-flush! root nsc)
            added (vec (drop (count rows0) @an/cost-cert-rows))
            left @an/cost-pending
            want (infer/cert-rows q (infer/record-certificate q (an/cost-core-of q init)))]
        (reset! an/cost-cert-rows rows0)
        (reset! an/cost-pending pend0)
        (is (= [] left))
        (is (seq want))
        (is (= want added) (pr-str added))
        (is (not-any? (fn [r] (str/starts-with? r "u7-once/not-this-root ")) added))))))
