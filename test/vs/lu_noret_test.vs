;; EM7 C4 — the callee's summary (analyzer.vs lu-note-noret! / lu-use-call): a defn's param that the body only reads is
;; noted; a fresh local passed to such a position is a read, so A1 drops it when the body is done with it; a param that
;; escapes (kept, returned, passed to a fn without a note), a local call head of the same name, a later def without the
;; property, and any callee outside the corpus (vs.*) — a session redefines those — leave the drop unmade. The rewrite
;; is read off lu-let-form's output (nil: nothing dropped).
(ns lu-noret-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.reader :as rd]
            [vs.analyzer :as an]
            [vs.analyzer-scope :as sc]))

(defn- form [s] (first (rd/read-string-all s nil)))
(def ^:private tns (sc/nsc-new "vs.lu-noret-probe"))   ;; corpus-shaped: only a vs.* callee's summary is read
(def ^:private uns (sc/nsc-new "user"))
(defn- note! [nm init] (an/lu-note-def! (str "vs.lu-noret-probe/" nm) (form init) tns (sc/sc-new)))
(defn- noted? [nm a i] (an/lu-noret? (str "vs.lu-noret-probe/" nm) a i))
(defn- rewrite [s] (an/lu-let-form (form s) tns (sc/sc-new)))
(defn- drops? [s] (let [r (rewrite s)] (and (not (nil? r)) (>= (.indexOf (pr-str r) "rt-drop-own") 0))))

(deftest a-reading-param-is-noted
  (note! "rd" "(fn [v] (+ (count v) (if (nth v 0) 1 0)))")
  (is (noted? "rd" 1 0))
  (note! "rd2" "(fn [w] (inc (rd w)))")
  (testing "a param passed on to a noted position is read"
    (is (noted? "rd2" 1 0))))

(deftest an-escaping-param-is-not-noted
  (note! "keep!" "(fn [v] (swap! sink conj v) 0)")
  (note! "same" "(fn [v] v)")
  (note! "two" "(fn [a b] (count a))")
  (note! "loc" "(fn [rd w] (rd w))")
  (is (not (noted? "keep!" 1 0)))
  (is (not (noted? "same" 1 0)))
  (testing "per position: a read, and b unused (a read of nothing)"
    (is (noted? "two" 2 0))
    (is (noted? "two" 2 1)))
  (testing "a call head that names a param is the local's, never the noted def's"
    (is (not (noted? "loc" 2 1)))))

(deftest a-fresh-local-passed-to-a-reader-is-dropped
  (note! "rd" "(fn [v] (+ (count v) (if (nth v 0) 1 0)))")
  (note! "keep!" "(fn [v] (swap! sink conj v) 0)")
  (is (drops? "(let [v [x i]] (+ 1 (rd v)))"))
  (is (not (drops? "(let [v [x i]] (+ 1 (keep! v)))")))
  (testing "a let-bound head of the same name is the local"
    (is (not (drops? "(let [rd (fn [a] (swap! s conj a)) v [x i]] (rd v))"))))
  (testing "an arity the summary does not cover"
    (is (not (drops? "(let [v [x i]] (rd v 1))")))))

(deftest a-later-def-takes-the-note-back
  (note! "rd3" "(fn [v] (count v))")
  (is (drops? "(let [v [x i]] (rd3 v))"))
  (note! "rd3" "(fn [v] (swap! sink conj v))")
  (is (not (noted? "rd3" 1 0)))
  (is (not (drops? "(let [v [x i]] (rd3 v))"))))

(deftest a-session-callee-is-never-read
  ;; the session is a REPL: (defn g [x] (count x)) (defn f [] (let [v [1 2 3]] (g v) 1)) then (defn g [x] (reset! a x))
  ;; must leave the v f made alive, so f never drops on g's summary, whatever g's first def said
  (an/lu-note-def! "user/g" (form "(fn [x] (count x))") uns (sc/sc-new))
  (is (an/lu-noret? "user/g" 1 0))                                                ;; noted ...
  (is (nil? (an/lu-let-form (form "(let [v [1 2 3]] (g v) 1)") uns (sc/sc-new)))))   ;; ... never read: no drop
