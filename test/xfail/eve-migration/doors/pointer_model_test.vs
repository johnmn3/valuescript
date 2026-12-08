;; gaps: EM4-C8 · constraints: EM4/C8
;; pointer_model_test.vs — EM4 held half, C8 (2026-10-20 ET): the 4D pointer-value's contract (PROPOSAL.md §3,
;; vs/docs/contention-domains.md §2), run against a MODEL of the proposed vs.domain over VS's current atoms.
;; pointer_value_test.vs states the same contract against vs.domain itself and walls until the proposal is taken; this
;; file shows the contract is satisfiable as proposed — coordinates are data, a reference follows its atom, a lens
;; answers its own version or fails cleanly (:version-retired, :unresolvable), and never answers another version's data.
;;
;; The model (em4.domain-model below) is test code, not the implementation the proposal asks for: it keeps, per atom it
;; has been asked about, ONE side cell [version root] that a watch replaces on every write — so a version is paired with
;; its own root and a lens of version v reads v's root or nothing. The proposal keeps no side cell: the version is the
;; epoch the atom's retire queue already keys by, and a lens resolves while that epoch's root is current or pinned by the
;; deref's own form (PROPOSAL.md §3, "Resolution"). Pre-flip VS has one domain and no page owner, so the domain
;; coordinate is [0 0] here (peer 0: this process; local 0: the one slab).
(ns em4.domain-model
  (:refer-clojure :exclude [ref]))

(def ^:private registry (atom {}))      ;; atom id -> {:atom a :cell (atom [version root])}
(def ^:private by-atom (atom []))       ;; [[a id] …] — atoms are found by identity, never by value
(def ^:private next-id (atom 0))

(defn- id-of [a]
  (or (some (fn [[x id]] (when (identical? x a) id)) @by-atom)
      (let [id (swap! next-id inc)
            cell (atom [0 @a])]
        (add-watch a ::version
                   (fn [_ _ old new]
                     ;; a version is paired with the root it names: version v+1 is written only over v's own root
                     (swap! cell (fn [[v r]] (if (identical? r old) [(inc v) new] [v r])))))
        (swap! registry assoc id {:atom a :cell cell})
        (swap! by-atom conj [a id])
        id)))

(defn coords [p] (select-keys p [:domain :atom :version :path]))

(defn ref [a] {:domain [0 0] :atom (id-of a) :version nil :path []})
(defn lens [a path]
  (let [id (id-of a) [v _] @(:cell (get @registry id))]
    {:domain [0 0] :atom id :version v :path (vec path)}))
(defn lens* [m] (merge {:path []} m))

(defn- fail [k p] (throw (ex-info (str "pointer-value: " (name k)) {:vs.domain/failure k :coords (coords p)})))

(defn resolve-p
  "the value the pointer designates, or a clean failure — the deref the proposal makes of a pointer-value"
  [p]
  (let [e (when (= [0 0] (:domain p)) (get @registry (:atom p)))]
    (cond
      (nil? e) (fail :unresolvable p)
      (nil? (:version p)) (get-in @(:atom e) (:path p))
      :else (let [[v root] @(:cell e)]
              (if (= v (:version p))
                (get-in root (:path p))
                (fail :version-retired p))))))

(ns em4.pointer-model-test
  (:require [clojure.test :refer [deftest is testing]]
            [em4.domain-model :as dom]))

(defn- failure [p] (try (dom/resolve-p p) nil (catch :default e (:vs.domain/failure (ex-data e)))))

(deftest an-atom-reference-follows-the-atom
  (let [a (atom {:x 1}) r (dom/ref a)]
    (is (= {:x 1} (dom/resolve-p r)))
    (swap! a assoc :x 2)
    (is (= {:x 2} (dom/resolve-p r)))))

(deftest a-lens-reads-its-own-version
  (let [a (atom {:x {:y 1}}) l (dom/lens a [:x])]
    (is (= {:y 1} (dom/resolve-p l)))
    (is (= [:x] (:path (dom/coords l))))
    (is (= #{:domain :atom :version :path} (set (keys (dom/coords l)))) "domain, atom, version, path")))

(deftest a-lens-on-a-superseded-version-fails-cleanly
  (let [a (atom {:x {:y 1}}) l (dom/lens a [:x])]
    (swap! a assoc :x {:y 2})
    (dotimes [i 100] (swap! a assoc :churn i))
    (is (= :version-retired (failure l)) "never {:y 2}, never garbage")
    (testing "a write that changes nothing at the path still supersedes the version"
      (let [l2 (dom/lens a [:x])]
        (swap! a assoc :churn :again)
        (is (= :version-retired (failure l2)))))))

(deftest a-pointer-value-stored-in-another-atom-is-inert-data
  (let [a (atom {:x {:y 1}}) b (atom {})]
    (swap! b assoc :p (dom/ref a) :l (dom/lens a [:x]))
    (dotimes [i 100] (swap! a assoc :churn i))
    (is (= 1 (get-in (dom/resolve-p (:p @b)) [:x :y])) "the reference: a's current value")
    (is (= :version-retired (failure (:l @b))) "the lens: a clean failure, its version gone")
    (is (map? (:l @b)) "stored, it is coordinates — b holds nothing of a's")))

(deftest an-unresolvable-pointer-fails-cleanly
  (is (= :unresolvable (failure (dom/lens* {:domain [0 999999] :atom 424242 :version 7 :path [:x]}))))
  (is (= :unresolvable (failure (dom/lens* {:domain [0 0] :atom 424242 :version 0 :path [:x]})))))
