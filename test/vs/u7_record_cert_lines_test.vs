(ns u7-record-cert-lines-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §3 step 6): every definition record eve's mint writes takes the
   certificate lines its minting session noted for it. Two writer defects (vs.toolchain.records) left 176 of #16's
   re-minted records (4fcc07a6a26) ABSENT at gate 22 while their certificates computed:
   (1) a rest arm took the rows of its own name only, and the session notes them under its definition's name, q. The
       arm is `\\x01va<q>`, or `va<q>` where the 0x01 byte is lost (a variadic macro's record). 91 rest arms read
       ABSENT (76 `\\x01va`, 15 `va`); eve.core/assoc carries a certificate, \\x01vaeve.core/assoc none. Fixed by
       unit-cost-lines.
   (2) a definition framed by reach that goes home (units-every) was built bare, after units-of had given every other
       unit its name's facts. 87 such records (`order 1000000`, every one) carried no `cost` line: eve.mem/-load-i32 and
       seven more of eve.mem's methods, 47 protocols' `--vs-fn`, eve.flat.chunk/col-min, ->Ctx, Ctx--vs-new …, and
       the rest arms of vs.interop/construct and invoke. The same definitions, re-analyzed in a session on the same
       image, all certify (u7-probe v2, ts/mailbox out/u7-probe2.txt, 0 THREW). Fixed by unit-facts! and home-unit."
  (:require [clojure.test :refer [deftest is]]
            [vs.toolchain.records :as rec]
            [vs.toolchain.bytes :as b]))

(def costs {"eve.core/assoc" ["cost v1 resources=blocks axioms=sha256:00" "cost none :any 3"]
            "eve.host/locking" ["cost v1 resources=blocks axioms=sha256:00" "cost none :any 1"]
            "eve.mem/-load-i32" ["cost v1 resources=blocks axioms=sha256:00" "cost none :any 1"]
            "vs.interop/construct" ["cost v1 resources=blocks axioms=sha256:00" "cost none :any 2"]})

(def facts {:tys {"eve.mem/-load-i32" "(Fn [Any Any] Any)"}
            :costs costs
            :xs {"eve.mem/-load-i32" {:r0 7 :lines ["typed (Fn [Any Any] Any)"]}}})

(defn- arm [q] (rec/cat* (b/byte-str 1) "va" q))   ;; a rest arm's record name, the 0x01 byte kept (records.vs va-name)

;; ── (1) a rest arm's lines: unit-cost-lines

(deftest a-definition-takes-its-own-lines
  (is (= (get costs "eve.core/assoc") (rec/unit-cost-lines costs "eve.core/assoc"))))

(deftest a-rest-arm-takes-its-definition-s-lines
  (is (= 1 (.charCodeAt (arm "eve.core/assoc") 0)) "the fixture's name begins with the byte 0x01")
  (is (= (get costs "eve.core/assoc") (rec/unit-cost-lines costs (arm "eve.core/assoc"))))
  (is (= (get costs "eve.host/locking") (rec/unit-cost-lines costs "vaeve.host/locking"))))

(deftest a-name-with-no-lines-takes-none
  (is (nil? (rec/unit-cost-lines costs "eve.core/dissoc")))
  (is (nil? (rec/unit-cost-lines costs (arm "eve.core/dissoc"))))
  (is (nil? (rec/unit-cost-lines costs nil))))

(deftest a-name-s-own-lines-come-first
  (let [cs (assoc costs "vaeve.x/y" ["cost v1 own"] "eve.x/y" ["cost v1 definition"])]
    (is (= ["cost v1 own"] (rec/unit-cost-lines cs "vaeve.x/y")))))

;; ── (2) every unit takes its name's facts: unit-facts!, home-unit

(deftest a-unit-takes-its-name-s-facts
  (let [u (rec/unit-facts! (atom {:name "eve.mem/-load-i32" :r0 3 :inline []}) facts)]
    (is (= (get costs "eve.mem/-load-i32") (:cost @u)))
    (is (= "(Fn [Any Any] Any)" (:type @u)))
    (is (= ["typed (Fn [Any Any] Any)"] (:typed @u)))
    (is (= 3 (:r0 @u)) "the unit's own fields stay")))

(deftest a-unit-with-no-facts-takes-none
  (let [u (rec/unit-facts! (atom {:name "eve.flat.chunk/col-min"}) facts)]
    (is (nil? (:cost @u)))
    (is (nil? (:type @u)))
    (is (= [] (:typed @u)))))

(deftest a-definition-sent-home-takes-its-certificate
  (let [u (rec/home-unit "eve.mem/-load-i32" [41 40 41] "vendor/eve/src/eve/mem.cljc" 2453 facts)]
    (is (= (get costs "eve.mem/-load-i32") (:cost @u)) "the lines the session noted under its name")
    (is (= "(Fn [Any Any] Any)" (:type @u)))
    (is (= ["typed (Fn [Any Any] Any)"] (:typed @u)))
    (is (= "eve.mem/-load-i32" (:name @u)))
    (is (= [40 41] (:idxs @u)) "its record indices, once each, in order")
    (is (= 40 (:r0 @u)))
    (is (= 3 (:nr @u)) "nr counts ix as given, as the bare unit did")
    (is (= "vendor/eve/src/eve/mem.cljc" (:source @u)))
    (is (= 2453 (:req @u)))
    (is (= 1000000 (:seq @u)) "written after its form's own definitions (`order 1000000`)")
    (is (= [] (:inline @u)))))

(deftest a-rest-arm-sent-home-takes-its-definition-s-certificate
  (let [u (rec/home-unit (arm "vs.interop/construct") [9] "src/vs/interop.vs" 12 facts)]
    (is (= (get costs "vs.interop/construct") (:cost @u)))))
