;; gaps: TS-U8.10
(ns ab-switches-test
  "Unit 8 of docs/type-system/PLAN.md (spec docs/type-system/U8-retire-shape-passes.md §2.1-2.2, step 0): the A/B that
   proves a shape pass subsumed must be able to switch the pass off in the compile that runs the pins, and a switch the
   guest compiler reads must reach it. Today it does not: src/vs/main/build.vs guest-env-args (251-260), the --env list
   the front hands the builder (builder-argv), names neither VS_ZH, VS_SBV, VS_KSR nor VS_PAR, though analyzer.vs reads
   all four (12354, 962, 14091, 8605); and guest-switches (262-265), the list the compile cache keys on, names none of
   them either. So `VS_ZH=0 bin/vs test …` can run the pass it means to turn off, and a cached module built with the
   pass can answer a run without it. build.vs:253-256 records the same defect, measured, for VS_T1 (a byte-equal module
   with and without the switch). The museum runner sets its lanes' switches in the probe's environment
   (src/vs/toolchain/museum_run.vs:73, header line 19), and its run modes reach the compile through `bin/vs run` or
   `vs compile`, so the same lists decide whether a museum lane switches anything (NOT VERIFIED by a run).
   What this pins: (1) VS_SHAPE_OFF, the per-pass A/B switch of spec §2.1, is read by analyzer.vs and is in both of
   build.vs's lists while any subsumed pass is in the tree; (2) every VS_ZH / VS_SBV / VS_KSR / VS_PAR switch the
   analyzer reads is in both lists; (3) a switch the analyzer no longer reads is named by no forwarding list and by no
   museum lane (museum.vs:231 lane-switch, museum_run.vs:73), so a retirement removes its switch everywhere in the
   same commit (spec §3 step 3).
   Red today: (1) nothing reads VS_SHAPE_OFF; (2) the four switches are read and in neither list."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(def analyzer-src (slurp "src/vs/analyzer.vs"))
(def build-src (slurp "src/vs/main/build.vs"))
(def museum-src (str (slurp "src/vs/toolchain/museum.vs") (slurp "src/vs/toolchain/museum_run.vs")))

(defn- between [s from to]
  (let [i (str/index-of s from)]
    (if (nil? i) "" (let [j (str/index-of s to (+ i (count from)))] (subs s i (if (nil? j) (count s) j))))))

;; the two lists, as build.vs spells them: guest-env-args' defn up to guest-switches, and guest-switches' vector
(def env-args-src (between build-src "(defn guest-env-args" "(def guest-switches"))
(def switches-src (between build-src "(def guest-switches" "])"))
(defn- reads? [src sw] (str/includes? src (str "(System/getenv \"" sw "\")")))
(defn- named? [src sw] (str/includes? src (str "\"" sw "\"")))

(deftest ts-u8-10-the-lists-are-found
  (is (named? env-args-src "VS_F1") "guest-env-args was located (it names VS_F1 today)")
  (is (named? switches-src "VS_F1") "guest-switches was located (it names VS_F1 today)"))

(def subsumed-markers
  ["(defn esc-sra-let " "(defn ua-let-form1 " "(defn zh-loop-site " "(defn ksr-walk-top " "(defn sbv-let-form "
   "(defn rv-form " "(defn rvm-hit " "(defn cvw-loop-form " "(defn lu-let-form " "(defn line-src-form "
   "(defn rng-doseq-form " "(defn sc-loop-site " "(defn tc-loop-site " "(defn rm-site " "(defn zh-sp-site "
   "(defn zh-site " "(defn f6-lin-site " "(defn tuple-lit? " "(vs.macros/auto-walk-form f1 true)"])

(deftest ts-u8-10-the-a-b-switch-reaches-the-guest
  (when (some #(str/includes? analyzer-src %) subsumed-markers)
    (is (reads? analyzer-src "VS_SHAPE_OFF") "analyzer.vs reads VS_SHAPE_OFF while a subsumed pass remains")
    (is (named? env-args-src "VS_SHAPE_OFF") "guest-env-args forwards VS_SHAPE_OFF to the builder")
    (is (named? switches-src "VS_SHAPE_OFF") "guest-switches keys the compile cache on VS_SHAPE_OFF")))

(deftest ts-u8-10-a-read-switch-is-forwarded-a-retired-one-is-named-nowhere
  (doseq [sw ["VS_ZH" "VS_SBV" "VS_KSR" "VS_PAR"]]
    (testing sw
      (if (reads? analyzer-src sw)
        (do (is (named? env-args-src sw) "read by the guest, so guest-env-args forwards it")
            (is (named? switches-src sw) "read by the guest, so the compile cache keys on it"))
        (do (is (not (named? env-args-src sw)) "retired, so not forwarded")
            (is (not (named? switches-src sw)) "retired, so not a cache key")
            (is (not (named? museum-src sw)) "retired, so no museum lane switches it"))))))

;; (4) added 2026-12-18 (written, NOT BUILT, NOT TESTED). The front's context holds only the variables src/vs/main.vs
;; env-names lists (src/vs/main/front.vs `environment`), and guest-env-args reads the context, so a switch in both lists
;; above and missing from env-names still reaches no compile (VS_T1's defect, main.vs's own note). Step 1 wrote the two
;; lists and not this one
(def env-names-src (between (slurp "src/vs/main.vs") "(def env-names" "])"))

(deftest ts-u8-10-a-forwarded-switch-is-in-the-fronts-context
  (is (named? env-names-src "VS_F1") "env-names was located (it names VS_F1 today)")
  (doseq [sw ["VS_SHAPE_OFF" "VS_ZH" "VS_SBV" "VS_KSR" "VS_PAR"]]
    (testing sw
      (if (named? env-args-src sw)
        (is (named? env-names-src sw) "forwarded by guest-env-args, so the front's context holds it")
        (is (not (named? env-names-src sw)) "not forwarded, so the front does not list it")))))
