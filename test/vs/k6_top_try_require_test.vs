(ns k6-top-try-require-test
  (:require [clojure.test :refer [deftest is]]))

;; A top-level (try (require …) (catch … (require …))): the optional-dependency idiom. instaparse/viz.clj opens with
;; (try (require '[rhizome.viz :as r]) (catch Exception e (require '[instaparse.viz-not-found :as r]))) and calls r/…
;; after it. MEASURED before (2026-12-09, usermanager on the default core, session row `E 5 1758 2 … No such namespace:
;; r`): a require nested in try made no alias, so the forms after it refused r. analyzer.vs top-try-load-form decides
;; the try at compile time, as the load would: the body when every lib it names is present, the catch's body otherwise.

(try (require '[no.such.lib-for-this-test :as r]) (catch Exception e (require '[clojure.string :as r])))
(try (require '[clojure.string :as s2]) (catch Exception e (require '[no.such.lib-for-this-test :as s2])))

(deftest the-catch-require-stands-when-the-lib-is-absent
  (is (= "AB" (r/upper-case "ab"))))

(deftest the-body-require-stands-when-the-lib-is-present
  (is (= "x,y" (s2/join "," ["x" "y"]))))
