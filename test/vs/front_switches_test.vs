(ns front-switches-test
  "Every switch the compiler reads from its environment reaches it from the native command. A switch the front does not hand over
   changes nothing and says nothing: VS_T1 (2026-12-03), then VS_PAR and seven more (2026-12-25). The compiler's sources are read for
   the names, so a new switch the front does not know fails here."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.main :as front]
            [vs.main.build :as build]
            [vs.main.fs :as fs]))

(def sources ["src/vs/analyzer.vs" "src/vs/jit_wasm.vs" "src/vs/macros.vs" "src/vs/jit/runtime_abi.vs"])

(defn- names-in
  "every \"VS_...\" literal of t: a switch is read by getenv, or by a helper given its name (w5-f3-on-bit), so the literals are the list"
  [t]
  (filter (fn [p] (re-matches #"VS_[A-Za-z0-9_]+" p)) (str/split t #"\"")))

(defn- handed "the switch names the front gives the compiler when each of names is set" [names]
  (let [ctx (front/context "/" "/" (into {} (map (fn [n] [n "x"]) names)))]
    (set (map (fn [w] (first (str/split w #"="))) (remove (fn [w] (= w "--env")) (build/guest-env-args ctx))))))

(defn- refusal "what guest-env-args says when only n is set to v, or nil" [n v]
  (try (build/guest-env-args (front/context "/" "/" {n v})) nil (catch Exception e e)))

(deftest every-switch-of-the-compiler-reaches-it
  (let [names (set (mapcat (fn [f] (names-in (slurp f))) sources))
        got (handed names)]
    (is (contains? names "VS_PAR") "the scan finds a getenv")
    (is (contains? names "VS_F3i") "the scan finds a name given to a helper")
    (doseq [n (sort names)]
      (is (contains? got n) (str n " is read by the compiler and not handed to it"))
      (is (some (fn [e] (= e n)) front/env-names) (str n " is read by the compiler and the front never sees it")))))

(deftest a-switch-that-would-change-nothing-is-refused-by-name
  (let [read* (set (mapcat (fn [f] (names-in (slurp f))) sources))]
    (doseq [n ["VS_F2" "VS_F4" "VS_F6_LINES" "VS_LINEVIEW" "VS_ROW" "VS_EVE_STREAM"]]   ; spelled here, so the file compiles over a front without the refusals
      (is (not (contains? read* n)) (str n " is read again: hand it over"))
      (is (some (fn [e] (= e n)) front/env-names) (str n " can be refused only if the front sees it"))
      (let [e (refusal n "0")]
        (is (some? e) (str n "=0 is refused"))
        (is (= 2 (:vs.main/exit (ex-data e))))
        (is (str/includes? (or (ex-message e) "") n) "by its name")))
    (is (nil? (refusal "VS_EVE_STREAM" "1")) "the default, spelled out")
    (is (= [] (build/guest-env-args (front/context "/" "/" {}))) "nothing set, nothing said")))

(deftest every-variable-the-front-reads-reaches-it
  (let [files (filter (fn [n] (str/ends-with? n ".vs")) (fs/list-names "src/vs/main"))
        read* (set (mapcat (fn [f] (map (fn [p] (subs p 0 (str/index-of p "\""))) (rest (str/split (slurp (str "src/vs/main/" f)) #"\(env ctx \"")))) files))]
    (is (contains? read* "VS_AOT") "the scan finds the names")
    (doseq [n (sort read*)] (is (some (fn [e] (= e n)) front/env-names) (str n " is read from the context and never put there")))))
