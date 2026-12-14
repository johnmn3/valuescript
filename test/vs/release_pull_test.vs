;; vs-test-timeout: 600
(ns release-pull-test
  "VS_RELEASE_PULL=0 means the release store is used as it is (docs/release/RELEASE-MODEL.md): nothing is pulled, and a blob
   the command needs that the store lacks is a clear refusal. MEASURED 2026-12-13 at 3298335813a, a fresh cache:
   `VS_RELEASE_PULL=0 bin/vs release check` printed 'release-store pull: 67 blobs copied from r8-artifacts/records-image'
   (exit 0, the store went from 0 to 67 blobs, 150 MB) — release-tool pulled the whole store whenever the pinned release
   tool's own blob was missing, whatever VS_RELEASE_PULL said. The pull decision is release-tool-pull?, the refusal
   release-tool-missing, and every pull call in vs.main.run goes through one of them or release-pull-off?."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main :as main]
            [vs.main.compose :as c]
            [vs.main.run :as run]))

(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

(def ctx (main/context "" "/" {}))
(def off (c/with-env ctx "VS_RELEASE_PULL" "0"))
(def on (c/with-env ctx "VS_RELEASE_PULL" "1"))
(def want "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")

(deftest pull-switch
  (testing "VS_RELEASE_PULL=0 is off; unset and any other value are on"
    (is (true? (run/release-pull-off? off)))
    (is (false? (run/release-pull-off? ctx)))
    (is (false? (run/release-pull-off? on)))))

(deftest release-tool-blob-is-pulled-only-when-allowed
  (testing "pulling on (the default): a missing tool blob is pulled, a present one is not"
    (is (true? (run/release-tool-pull? ctx false)))
    (is (true? (run/release-tool-pull? on false)))
    (is (false? (run/release-tool-pull? ctx true))))
  (testing "VS_RELEASE_PULL=0: nothing is pulled, missing or not"
    (is (false? (run/release-tool-pull? off false)))
    (is (false? (run/release-tool-pull? off true)))))

(deftest missing-blob-is-a-clear-refusal
  (let [m (run/release-tool-missing off want "/the/store")]
    (is (has-sub m "the pinned release tool 0123456789abcdef is not in the store /the/store"))
    (is (has-sub m "VS_RELEASE_PULL=0"))
    (is (has-sub m "vs release pull")))
  (testing "with pulling on, the refusal is the plain one"
    (is (not (has-sub (run/release-tool-missing ctx want "/the/store") "VS_RELEASE_PULL")))))

(deftest every-pull-call-is-guarded
  (let [t (slurp-try "src/vs/main/run.vs")
        calls (loop [from 0 acc []]
                (let [i (str/index-of t "(release-store-run ctx \"pull\" true)" from)]
                  (if (nil? i) acc (recur (inc i) (conj acc i)))))]
    (is (= 2 (count calls)))
    (doseq [i calls]
      (let [ctx-text (subs t (max 0 (- i 120)) i)]
        (is (or (has-sub ctx-text "release-pull-off?") (has-sub ctx-text "release-tool-pull?")))))))
