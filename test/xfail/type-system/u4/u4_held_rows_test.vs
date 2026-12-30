;; vs-test-timeout: 300
;; gaps: TS-U4.3
(ns u4-held-rows-test
  "Unit 4 (docs/type-system/U4-capabilities.md §2.10, §3.3 second wave) — what a record's `caps` line is held to by
   vs.toolchain.caps/check-held-rows!, the check release.vs's verdict and records-findings call. Written 2026-12-18,
   NOT BUILT, NOT RUN: parked here until a built compiler has run it.
   The line is the row the compile held when the definition was reached, so it can leave out a callee's capability
   (a callee defined later, or minted in another session). The check holds it to what every correct compile keeps:
   real caps-direct claims, at least its own direct caps, nothing its deps cannot reach, nothing outside its
   library's caps. Fixture records, as test/vs/u4_labels_test.vs builds them; nothing here compiles."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.caps :as caps]
            [vs.toolchain.release :as rel]))

(defn- thrown-msg [f] (try (f) nil (catch Exception e (ex-message e))))
(defn- has-sub [s sub] (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))
(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))

(def bundle (read-string (slurp-try "test/fixtures/release/caps/bundle.edn")))

(defn- rec-text [nm leaves extra]
  (str "vs-record 1\nname " nm "\n"
       (str/join (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves))
       extra))

(defn- rec-ents [nm leaves deps extra]
  (let [d (str "records/" nm)]
    {(str d "/record") (rec-text nm leaves extra)
     (str d "/deps") (str (str/join "\n" deps) (if (seq deps) "\n" ""))}))

(def env-line "caps wasi:cli/environment\ncaps-direct wasi:cli/environment System/getenv\ncaps-path wasi:cli/environment fixture.env/h System/getenv\n")

;; h reads the environment itself; k calls h; g is pure
(def closed
  (merge (rec-ents "fixture.env/h" ["System/getenv"] ["System/getenv"] env-line)
         (rec-ents "fixture.env/k" ["fixture.env/h"] ["fixture.env/h"]
                   "caps wasi:cli/environment\ncaps-path wasi:cli/environment fixture.env/k fixture.env/h System/getenv\n")
         (rec-ents "fixture.pure/g" [] [] "caps\n")))

(deftest a-tree-of-closed-rows-is-held
  (is (= {:checked 3 :bare 0} (caps/check-held-rows! (rel/image-records closed) bundle))))

(deftest a-row-written-before-its-callee-was-known-is-held
  (testing "k was compiled before h had a row (h is defined later in the file): its line is empty, and that is a correct compile"
    (let [early (merge closed (rec-ents "fixture.env/k" ["fixture.env/h"] ["fixture.env/h"] "caps\n"))]
      (is (= {:checked 3 :bare 0} (caps/check-held-rows! (rel/image-records early) bundle)))))
  (testing "held over the touched records alone, as a delta's verdict asks"
    (let [early (merge closed (rec-ents "fixture.env/k" ["fixture.env/h"] ["fixture.env/h"] "caps\n"))]
      (is (= {:checked 2 :bare 0}
             (caps/check-held-rows! (rel/image-records early) bundle ["fixture.env/h" "fixture.env/k"]))))))

(deftest a-wrong-row-is-still-refused
  (testing "a line that leaves out the record's own direct capability"
    (let [lie (merge closed (rec-ents "fixture.env/h" ["System/getenv"] ["System/getenv"]
                                      "caps\ncaps-direct wasi:cli/environment System/getenv\n"))
          m (thrown-msg #(caps/check-held-rows! (rel/image-records lie) bundle))]
      (is (has-sub m "CAP REFUSED: record fixture.env/h claims caps #{}"))
      (is (has-sub m "leaves out its own caps-direct wasi:cli/environment System/getenv"))))
  (testing "a line that claims a capability nothing in its deps reaches"
    (let [lie (merge closed (rec-ents "fixture.env/k" [] [] "caps wasi:cli/environment\n"))
          m (thrown-msg #(caps/check-held-rows! (rel/image-records lie) bundle))]
      (is (has-sub m "CAP REFUSED: record fixture.env/k claims caps"))
      (is (has-sub m "it reaches none of"))))
  (testing "a caps-direct line naming a host Var the record does not import"
    (let [lie (merge closed (rec-ents "fixture.pure/g" [] []
                                      "caps wasi:cli/environment\ncaps-direct wasi:cli/environment System/getenv\n"))]
      (is (has-sub (thrown-msg #(caps/check-held-rows! (rel/image-records lie) bundle)) "a name the record does not import"))))
  (testing "an honest row outside its library's caps (fixture/pure holds #{})"
    (let [wide (merge closed (rec-ents "fixture.pure/g" ["System/getenv"] ["System/getenv"]
                                       "caps wasi:cli/environment\ncaps-direct wasi:cli/environment System/getenv\n"))]
      (is (has-sub (thrown-msg #(caps/check-held-rows! (rel/image-records wide) bundle)) "outside its caps")))))

(deftest a-record-with-no-line-is-left-to-the-proof-by-name
  (let [bare (merge closed (rec-ents "fixture.pure/g" [] [] ""))]
    (is (= {:checked 2 :bare 1} (caps/check-held-rows! (rel/image-records bare) bundle)))))
