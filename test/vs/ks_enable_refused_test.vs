;; vs-test-timeout: 300
(ns ks-enable-refused-test
  (:require [clojure.test :refer [deftest is testing]]))

;; THE HOIST's LOUD REFUSAL (U5.1 S3, ruling D5-16 condition 2, 2026-10-30: "A ks_enable that the hoist cannot honor —
;; inside a form whose reads are hoisted — REFUSES loudly (trap or error at the enable), never reads wrong silently; pin
;; that refusal with a deftest"). THE LINK gives every program body that touches memory 0 a keyed twin and picks one of
;; the two once, at the body's entry (header word 480). An enable inside a deftest body — a fn body, which may read after
;; the call in its plaintext form, and whose callers may too — is therefore retargeted by the link to the refusal leg
;; (`leg:runtime.ks-enable-refused`), and one reached through a value or a fn the link did not see as the enable's own
;; call site reaches the general `vs.core/rt-ks-enable` row, which refuses the same way. Each refusal is a catchable
;; IllegalStateException thrown AT the enable, before any state changes: the keystream stays off and the data reads as
;; written. The honored form — the enable as its own top-level form — is pinned by ks_enable_flip_test.vs and
;; ks_migration_test.vs.

(def before {:alpha [1 2 3] :beta "refusal-pin"})

(defn enable-from-a-fn [k] (js/kr.ks_enable k))

(deftest ks-enable-inside-a-hoisted-body-refuses
  (testing "the keystream starts off"
    (is (= 0 (js/kr.ks_enabled))))
  (testing "an enable in this body is refused at the call, with the ruling's message"
    (is (thrown-with-msg? IllegalStateException #"ks_enable inside a hoisted body"
          (js/kr.ks_enable 1024)))
    (is (thrown? Exception (js/kr.ks_enable 1024))))
  (testing "an enable in a fn this body calls, and in a closure, is refused the same way"
    (is (thrown? Exception (enable-from-a-fn 1024)))
    (is (thrown? Exception ((fn [] (js/kr.ks_enable 1024))))))
  (testing "a refusal changes nothing: still plaintext, the data as written"
    (is (= 0 (js/kr.ks_enabled)))
    (is (= {:alpha [1 2 3] :beta "refusal-pin"} before))))
