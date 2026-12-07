;; case-helpers.vs - the UP1 harness's verdict helpers. extract.vs places this text at the top of every
;; generated case program, in the default namespace (`user`), before the case's own forms; the trailer calls
;; `user/up1-report`, so a case that switches namespace still reaches it.
;;
;; Core fns are called qualified (clojure.core/...) so a case that later defines a core name in `user` cannot
;; reach into the verdict. Macros and special forms stay unqualified: VS does not expand a qualified macro.
;; A map entry is read with first / second, never key / val: the renderer must not depend on the functions a
;; corpus row tests (on the branch-base artifact key and val had no body, and 54 rows lost their diagnostics).
;;
;; The verdict is the corpus contract (vendor/jolt-conformance/test-conformance/SPEC.md, "Row schema"):
;; value-equality `=` between the value of :actual and the value of :expected, never printed form; an
;; :expected of :throws asserts that evaluating :actual raises. One stdout line `UP1-VERDICT <kind>`, and on
;; anything but a pass the bounded renderings `UP1-ACTUAL` / `UP1-EXPECTED` (diagnostics only, never compared); on a
;; :throws pass, `UP1-RAISED` with what was raised, so every :throws green says what it rests on.

(defn up1-force [v]
  ;; the oracle's force-deep (vendor/jolt-conformance/test-conformance/certify.clj): realize every key, value and
  ;; element, so a raise while realizing the row's value is raised inside its try, as it is on the JVM
  (cond
    (clojure.core/map? v) (doseq [e v] (up1-force (clojure.core/first e)) (up1-force (clojure.core/second e)))
    (clojure.core/coll? v) (doseq [x v] (up1-force x))
    :else nil)
  v)

(defn up1-bound [v d]
  (cond
    (clojure.core/> d 6) (clojure.core/symbol "...")
    (clojure.core/vector? v)
    (clojure.core/mapv (fn [x] (up1-bound x (clojure.core/inc d))) (clojure.core/take 32 v))
    (clojure.core/map? v)
    (clojure.core/into {} (clojure.core/map (fn [e] [(up1-bound (clojure.core/first e) (clojure.core/inc d))
                                                    (up1-bound (clojure.core/second e) (clojure.core/inc d))])
                                            (clojure.core/take 32 v)))
    (clojure.core/set? v)
    (clojure.core/into #{} (clojure.core/map (fn [x] (up1-bound x (clojure.core/inc d))) (clojure.core/take 32 v)))
    (clojure.core/sequential? v)
    (clojure.core/apply clojure.core/list
                        (clojure.core/map (fn [x] (up1-bound x (clojure.core/inc d))) (clojure.core/take 32 v)))
    :else v))

(defn up1-show [r]
  (try
    (if (clojure.core/= :threw (clojure.core/first r))
      (clojure.core/str "#threw "
                        (clojure.core/pr-str (let [x (clojure.core/second r)]
                                               (or (clojure.core/ex-message x) x))))
      (clojure.core/pr-str (up1-bound (clojure.core/second r) 0)))
    (catch :default up1-x "#<unrenderable>")))

(defn up1-report [a e]
  (let [kind (cond
               (clojure.core/= :throws (clojure.core/first e))
               (if (clojure.core/= :threw (clojure.core/first a)) "pass" "fail-nothrow")
               (clojure.core/= :threw (clojure.core/first e)) "expected-threw"
               (clojure.core/= :threw (clojure.core/first a)) "fail-threw"
               :else
               (let [r (try [:ok (clojure.core/= (clojure.core/second a) (clojure.core/second e))]
                            (catch :default up1-x [:threw up1-x]))]
                 (cond
                   (clojure.core/= :threw (clojure.core/first r)) "compare-threw"
                   (clojure.core/true? (clojure.core/second r)) "pass"
                   :else "fail-value")))]
    (clojure.core/println (clojure.core/str "UP1-VERDICT " kind))
    (if (clojure.core/= kind "pass")
      (if (clojure.core/= :throws (clojure.core/first e))
        (clojure.core/println (clojure.core/str "UP1-RAISED " (up1-show a)))
        nil)
      (do
        (clojure.core/println (clojure.core/str "UP1-ACTUAL " (up1-show a)))
        (if (clojure.core/= :throws (clojure.core/first e))
          nil
          (clojure.core/println (clojure.core/str "UP1-EXPECTED " (up1-show e))))))))
