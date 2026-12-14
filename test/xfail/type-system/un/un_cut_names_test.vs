(ns un-cut-names-test
  "THE CUT NAMES (type-system unit N, L1; analyzer.vs, before num-ovf-name): the throw mode's inc and dec names are cut
   once from a constant that names no row. \"vs.core/num-incx\" and \"vs.core/num-decx\" key closure rows of the core,
   and a bare constant of either text links as the row's closure cid (THE LINK's rule (3), boot.vs lk_dsite), not as the
   name. MEASURED 2026-12-14 on L1's pair 98ba674453d81b6e: num-ovf-name, num-core-name, num-full-name and four
   jit_wasm.vs name tests read num-incx's and num-decx's closure-row globals; the clean pair 427bca2a7acd79af has
   neither arm in invoke/d1.
   This file cuts its own expected names the same way: a program's constants link by the same rule.
   Red until L1's pair lands; it moves to test/vs then."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]
            [vs.jit-wasm :as jw]))

(def incx (subs "vs.core/num-incx " 0 16))
(def decx (subs "vs.core/num-decx " 0 16))

(deftest the-cut-names-are-the-names
  (is (string? an/num-incx-name) "a string, not the row's closure")
  (is (= incx an/num-incx-name))
  (is (string? an/num-decx-name))
  (is (= decx an/num-decx-name)))

(deftest the-jit-knows-them-as-checked
  (is (true? (jw/w5-ovf-checked-name? incx)))
  (is (true? (jw/w5-ovf-checked-name? decx)))
  (is (= 4 (jw/w5-rung-opname incx)))
  (is (= 5 (jw/w5-rung-opname decx))))

(deftest the-throw-mode-routes-inc-and-dec-to-them
  (let [ns (sc/nsc-new "un.cut-names")
        inc-name (subs "vs.core/num-inc " 0 15)
        dec-name (subs "vs.core/num-dec " 0 15)]
    (if (an/ovf-throw? ns)
      (testing "--long-overflow throw"
        (is (= incx (an/num-ovf-name ns inc-name)))
        (is (= decx (an/num-ovf-name ns dec-name))))
      (testing "wrap: the name stays"
        (is (= inc-name (an/num-ovf-name ns inc-name)))
        (is (= dec-name (an/num-ovf-name ns dec-name)))))))

(deftest the-sources-hold-no-bare-constant
  (doseq [f ["src/vs/analyzer.vs" "src/vs/jit_wasm.vs"]]
    (let [src (slurp f)]
      (is (not (str/includes? src (str "\"" incx "\""))) f)
      (is (not (str/includes? src (str "\"" decx "\""))) f))))
