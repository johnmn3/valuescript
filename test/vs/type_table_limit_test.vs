(ns type-table-limit-test
  "THE TYPE TABLE's long texts (U1 §2.6; b32915a4f3a): the bundle a builder installs carries only the texts its install
   holds. boot.vs ses_install made each tag 11 text with kernel string_intern, which answers -1 past 10,216 B
   (string_create has no class past 10,240 B, string.vs). That -1 reached vs.analyzer/ty-install! as the text.
   MEASURED 2026-12-16 on pair a0388bd6 (#19): every harvest over #19's records threw \"block 000… is a block by content
   this slab does not hold\" at `inst`. 32 of the bundle's 13,337 texts are past the limit, eve.atom/jlog-checkpoint!
   (10,250 B) the first; a synthetic text installed at 10,216 B and threw at 10,217 B. A builder whose .names lists
   program/leg!stext (the install's text at any length) takes every text; any other builder takes texts of at most
   10,216 B, and callers of a left-out definition infer [:any [:no-summary <name>]]. The install itself is pinned by
   test/hosts/session/type_text_install.vs."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.toolchain.session :as ses]))

(defn- text [n] (apply str (repeat n "x")))

(def root (str (or (System/getenv "TMPDIR") "/tmp") "/type-table-limit-test-" (System/currentTimeMillis)))

(defn- builder-with-names
  "a builder path whose .names sidecar holds `lines`"
  [stem lines]
  (ses/mkdirs! root)
  (spit (str root "/" stem ".names") (str (str/join "\n" lines) "\n"))
  (str root "/" stem ".wasm"))

(deftest a-text-fits-within-the-limit
  (is (ses/type-fits? (text 10216) 10216) "10,216 B: the largest leaf kernel string_intern makes")
  (is (not (ses/type-fits? (text 10217) 10216)) "10,217 B: the first text #19's install threw on")
  (is (ses/type-fits? (text 65498) nil) "no limit: every text, #19's longest included")
  (is (not (ses/type-fits? nil nil)) "no text never goes in"))

(deftest a-builder-with-leg-stext-takes-every-text
  (let [b (builder-with-names "with" ["46\tvs.analyzer/ty-install!" "3888\tprogram/leg!sintern" "3889\tprogram/leg!stext"])]
    (is (ses/builder-long-texts? b))
    (is (nil? (ses/type-limit b)))))

(deftest a-builder-without-leg-stext-takes-the-limit
  (let [b (builder-with-names "without" ["46\tvs.analyzer/ty-install!" "3888\tprogram/leg!sintern"])]
    (is (ses/builder-types? b) "it reads tag 11")
    (is (not (ses/builder-long-texts? b)))
    (is (= 10216 (ses/type-limit b))))
  (is (= 10216 (ses/type-limit (str root "/none.wasm"))) "no .names sidecar: the limit"))

(def infos {"a/f" {:record {:type "[:fn [[:long] :long]]"} :record-sha "s1"}
            "a/g" {:record {:type (text 10217)} :record-sha "s2"}
            "a/h" {:record {} :record-sha "s3"}})

(deftest the-bundle-key-names-the-limit
  (is (= (ses/bundle-key "t" infos ["a/f"] true) (ses/bundle-key "t" infos ["a/f"] true nil))
      "no limit: the key it had")
  (is (not= (ses/bundle-key "t" infos ["a/f"] true) (ses/bundle-key "t" infos ["a/f"] true 10216))
      "a limited bundle is another bundle")
  (is (= (ses/bundle-key "t" infos ["a/f"] false) (ses/bundle-key "t" infos ["a/f"] false 10216))
      "no type table: no limit to name"))
