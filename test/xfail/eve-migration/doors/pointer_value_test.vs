;; gaps: EM4-C8 · constraints: EM4/C8
(ns em4.pointer-value-test
  "EM4 C8 (PROPOSAL.md §3) — the 4D pointer-value's contract (vs/docs/contention-domains.md §2): a pointer-value is
   data (domain, atom, version, path) that designates and never grants; it takes effect only through a deref at its
   point of use, and its resolution either answers the value or fails cleanly, there and then — never wrong data.
   Its two forms: an atom reference (unpinned: the atom's current value) and a lens (version-pinned: its version's
   subtree, or :version-retired once that version is gone).

   Written against the PROPOSED namespace vs.domain (ref, lens, coords, deref through clojure.core/deref), which does
   not exist: this file walls on every builder until the proposal is taken. It is the proposal's test, not a pin of
   today's behavior."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.domain :as dom]))

(defn- failure [p] (try (deref p) nil (catch :default e (:vs.domain/failure (ex-data e)))))

(deftest an-atom-reference-follows-the-atom
  (let [a (atom {:x 1}) r (dom/ref a)]
    (is (= {:x 1} @r))
    (swap! a assoc :x 2)
    (is (= {:x 2} @r))))

(deftest a-lens-reads-its-own-version
  (let [a (atom {:x {:y 1}}) l (dom/lens a [:x])]
    (is (= {:y 1} @l))
    (is (= [:x] (:path (dom/coords l))))
    (is (= 4 (count (dom/coords l))) "domain, atom, version, path")))

(deftest a-lens-on-a-superseded-version-fails-cleanly
  (let [a (atom {:x {:y 1}}) l (dom/lens a [:x])]
    (swap! a assoc :x {:y 2})
    (dotimes [i 100] (swap! a assoc :churn i))
    (is (= :version-retired (failure l)) "never {:y 2}, never garbage")))

(deftest a-pointer-value-stored-in-another-atom-is-inert
  (let [a (atom {:x {:y 1}}) b (atom {})]
    (swap! b assoc :p (dom/ref a) :l (dom/lens a [:x]))
    (dotimes [i 100] (swap! a assoc :churn i))
    (is (= 1 (get-in @(:p @b) [:x :y])) "the reference: a's current value")
    (let [l (:l @b) f (failure l)]
      (is (or (= :version-retired f) (and (nil? f) (= {:y 1} @l))) "the lens: its version's {:y 1}, or a clean failure"))))

(deftest an-unresolvable-pointer-fails-cleanly
  (let [p (dom/lens* {:domain [0 999999] :atom 424242 :version 7 :path [:x]})]
    (is (= :unresolvable (failure p)))))
