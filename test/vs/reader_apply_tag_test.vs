(ns reader-apply-tag-test
  (:require [clojure.test :refer [deftest is testing]]))

;; D6-71 pin for D6-69 item (3): vs.reader/vs-apply-tag's arms are native .vs now —
;; inst-literal builds the inst carrier in-module, tag-reader answers from the reader's
;; own surface, and #js refuses in-arm with NO __vs-markJs bridge. These rows call
;; vs-apply-tag DIRECTLY (a program's read-string routes #inst to vs-read-inst and
;; run-time unknown tags to *data-readers* at core level, neither of which is this
;; member). The kernel's u.f3 leg row for vs-apply-tag outlived (A) and bound ahead of the
;; member's record, so through the pair of source c50888b67 the #inst rows threw "#inst is not
;; supported"; the row is gone since 2026-12-04 (program_runtime.vs, #tag application) and the
;; member is reader.vs's.
;; The #js / #uuid / unknown-tag rows already agree on both pairs (the leg's answers
;; were the contract the native arms keep).
;; The #inst arm answers the reader's MAP FORM ({:vs-type "java.util.Date" :millis ms} as
;; the reader builds it, __vs-makeMap's form), not a value: a list form reads as a seq (the
;; #uuid rows), a map form does not. Its value is what the core's form->value step makes of
;; it (prog-h-misc-form-val, the step read-string and a macro's arguments take). MEASURED on
;; pair fedb195d8906a697 (2026-12-04): (get form :millis) nil and (vec form) throws; the
;; converted value is inst? with inst-ms 1577934245000, = to read-string's #inst.

(defn- rd [] (vs.reader/make-reader "" nil))

(defn- inst-millis [s]
  (try (inst-ms (vs.core/prog-h-misc-form-val (vs.reader/vs-apply-tag (rd) "inst" s)))
       (catch Exception e (str "THREW: " (ex-message e)))))

(deftest apply-tag-inst-test
  (testing "#inst forms through vs-apply-tag answer the :millis of the inst carrier"
    (is (= 1577923200000 (inst-millis "2020-01-02")))
    (is (= 1577934245000 (inst-millis "2020-01-02T03:04:05Z")))
    (is (= 1577925245000 (inst-millis "2020-01-02T03:04:05+02:30")))
    (is (= 1577952245000 (inst-millis "2020-01-02T03:04:05-05:00")))))

(deftest apply-tag-uuid-test
  (testing "#uuid wraps a string form as the 2-slot list (uuid form), a non-string passes through"
    (let [f (vs.reader/vs-apply-tag (rd) "uuid" "550e8400-e29b-41d4-a716-446655440000")]
      (is (= 2 (count f)))
      (is (= 'uuid (first f)))
      (is (= "550e8400-e29b-41d4-a716-446655440000" (nth f 1))))
    (is (= 7 (vs.reader/vs-apply-tag (rd) "uuid" 7)))))

(deftest apply-tag-js-refused-test
  (testing "#js refuses in-arm with the runtime's message, no bridge"
    (is (= "#js is not supported (no JavaScript host on this runtime)"
           (try (vs.reader/vs-apply-tag (rd) "js" {:a 1})
                (catch Exception e (ex-message e)))))))

(deftest apply-tag-unknown-test
  (testing "an unknown tag answers the 3-slot (tagged-literal :tag form) list"
    (let [f (vs.reader/vs-apply-tag (rd) "foo/bar" [1 2])]
      (is (= 3 (count f)))
      (is (= 'tagged-literal (first f)))
      ;; slot 1 is (reader-keyword tag nil): a keyword FORM object, whose equality is
      ;; identity, so it is pinned by presence, not by value (see the header note)
      (is (some? (nth f 1)))
      (is (= [1 2] (nth f 2))))))
