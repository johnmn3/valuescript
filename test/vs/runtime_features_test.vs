(ns runtime-features-test
  "Tests for runtime features: sleep, Thread/sleep, slurp (file I/O),
   atoms, watches, validators, and core data structure operations.
   Exercises the new core functions added to the runtime."
  (:require [clojure.test :refer [deftest is testing]]))


;; ============================================================================
;;  SECTION 1: sleep / Thread/sleep
;; ============================================================================

(deftest sleep-returns-nil
  (testing "sleep returns nil after completing"
    (let [result @(sleep 1)]
      (is (nil? result) "sleep should return nil"))))

(deftest thread-sleep-returns-nil
  (testing "Thread/sleep returns nil after completing"
    (let [result @(Thread/sleep 1)]
      (is (nil? result) "Thread/sleep should return nil"))))

(deftest sleep-minimum-delay
  (testing "sleep waits at least the requested milliseconds"
    (let [start (System/currentTimeMillis)
          _     @(sleep 50)
          elapsed (- (System/currentTimeMillis) start)]
      (is (>= elapsed 40) "sleep 50ms should take at least 40ms"))))

(deftest thread-sleep-minimum-delay
  (testing "Thread/sleep waits at least the requested ms"
    (let [start (System/currentTimeMillis)
          _     @(Thread/sleep 50)
          elapsed (- (System/currentTimeMillis) start)]
      (is (>= elapsed 40) "Thread/sleep 50ms should take at least 40ms"))))

(deftest sleep-zero-is-valid
  (testing "sleep 0 completes immediately"
    (let [result @(sleep 0)]
      (is (nil? result) "sleep 0 should complete"))))

(deftest sleep-then-check
  (testing "sleep on main thread then continue"
    (let [a (atom {:status :before})]
      @(sleep 10)
      (reset! a {:status :after})
      (is (= :after (:status @a)) "atom should be updated after sleep"))))


;; ============================================================================
;;  SECTION 2: slurp (file I/O)
;; ============================================================================

(deftest slurp-reads-file
  (testing "slurp reads a local file"
    (let [content (slurp "package.json")]
      (is (string? content) "slurp should return a string")
      (is (pos? (count content)) "file should have content"))))

(deftest slurp-file-not-found-throws
  (testing "slurp on nonexistent file throws"
    (let [result (try
                   (slurp "/nonexistent/path/to/file.txt")
                   :no-error
                   (catch Exception e
                     :caught))]
      (is (= :caught result) "slurp should throw on missing file"))))


;; ============================================================================
;;  SECTION 3: Atoms — core operations
;; ============================================================================

(deftest atom-create-deref
  (testing "atom creation and deref"
    (let [a (atom {:x 42})]
      (is (= 42 (:x @a))))))

(deftest atom-swap-inc
  (testing "swap! with update inc"
    (let [a (atom {:count 0})]
      (dotimes [_ 10] (swap! a update :count inc))
      (is (= 10 (:count @a))))))

(deftest atom-reset
  (testing "reset! replaces value"
    (let [a (atom {:old true})]
      (reset! a {:new true})
      (is (= {:new true} @a)))))

(deftest atom-swap-returns-new-val
  (testing "swap! returns the new value"
    (let [a (atom {:x 0})
          v (swap! a update :x + 5)]
      (is (= {:x 5} v))
      (is (= {:x 5} @a)))))

(deftest atom-swap-with-fn
  (testing "swap! with a multi-arg function"
    (let [a (atom {:x 10})]
      (swap! a update :x + 5 3)
      (is (= 18 (:x @a)) "swap! should apply + with extra args"))))

;; compare-and-set! compares by identity, as Clojure's (D75): the expected value is the one the atom holds, not an equal
;; one rebuilt — this case passed a second {:v 1} literal until 2026-12-04, which Clojure answers false too.
(deftest atom-compare-and-set
  (testing "compare-and-set! works on slab atoms"
    (let [v1 {:v 1} a (atom v1)]
      (is (= true (compare-and-set! a v1 {:v 2}))
          "CAS should succeed when the current value is the expected one")
      (is (= {:v 2} @a))
      (is (= false (compare-and-set! a {:v 999} {:v 3}))
          "CAS should fail when current value doesn't match old")
      (is (= false (compare-and-set! a {:v 2} {:v 3}))
          "CAS should fail on an equal value that is not the current one")
      (is (= {:v 2} @a)))))


;; ============================================================================
;;  SECTION 4: Watches
;; ============================================================================

(deftest atom-add-remove-watch
  (testing "add-watch fires on swap!, remove-watch stops it"
    (let [a       (atom {:x 0})
          log     (atom [])
          watcher (fn [key ref old-val new-val]
                    (swap! log conj {:old old-val :new new-val}))]
      (add-watch a :test-watch watcher)
      (swap! a update :x inc)
      (swap! a update :x inc)
      (is (= 2 (count @log)) "watch should fire twice")
      (is (= {:x 0} (:old (first @log))))
      (is (= {:x 1} (:new (first @log))))
      (remove-watch a :test-watch)
      (swap! a update :x inc)
      (is (= 2 (count @log)) "watch should not fire after remove"))))


;; ============================================================================
;;  SECTION 5: Validators
;; ============================================================================

(deftest atom-set-validator
  (testing "set-validator! rejects invalid values on reset!"
    (let [a (atom {:x 10})]
      (set-validator! a (fn [v] (pos? (:x v))))
      (swap! a update :x inc)
      (is (= 11 (:x @a)))
      (let [result (try
                     (reset! a {:x -1})
                     :no-error
                     (catch Exception e
                       :caught))]
        (is (= :caught result) "validator should reject negative :x")
        (is (= 11 (:x @a)) "atom should retain old value after rejection")))))

(deftest atom-validator-on-swap
  (testing "validator fires on swap! too"
    (let [a (atom {:count 5})]
      (set-validator! a (fn [v] (<= (:count v) 10)))
      (swap! a update :count + 3)
      (is (= 8 (:count @a)))
      (let [result (try
                     (swap! a update :count + 10)
                     :no-error
                     (catch Exception e
                       :caught))]
        (is (= :caught result) "validator should reject count > 10")
        (is (= 8 (:count @a)))))))

(deftest atom-get-validator
  (testing "get-validator returns the validator function"
    (let [a   (atom {:x 1})
          vfn (fn [v] true)]
      (is (nil? (get-validator a)) "no validator initially")
      (set-validator! a vfn)
      (is (some? (get-validator a)) "validator should be set"))))


;; ============================================================================
;;  SECTION 6: Misc core functions
;; ============================================================================

(deftest identity-returns-arg
  (testing "identity returns its argument"
    (is (= 42 (identity 42)))
    (is (= :foo (identity :foo)))))

(deftest constantly-returns-same
  (testing "constantly returns a fn that always returns the same value"
    (let [f (constantly :always)]
      (is (= :always (f)))
      (is (= :always (f 1 2 3))))))

(deftest juxt-combines-fns
  (testing "juxt combines multiple functions"
    (is (= [1 3] ((juxt first last) [1 2 3])))))


;; ============================================================================
;;  SECTION 7: Data structure operations via atoms
;;
;;  NOTE: These are ordered lightest to heaviest. The slab allocator
;;  has a finite initial budget; heavy tests that create many
;;  intermediate HAMT nodes go last to avoid starving later tests.
;; ============================================================================

(deftest atom-nested-map-operations
  (testing "assoc-in, update-in, get-in on nested maps in atoms"
    (let [a (atom {})]
      (swap! a assoc-in [:a :b :c] 42)
      (is (= 42 (get-in @a [:a :b :c])))
      (swap! a update-in [:a :b :c] + 8)
      (is (= 50 (get-in @a [:a :b :c]))))))

(deftest atom-vector-operations
  (testing "conj, pop on vectors in atoms"
    (let [a (atom [1 2 3])]
      (swap! a conj 4 5)
      (is (= [1 2 3 4 5] @a))
      (swap! a pop)
      (is (= [1 2 3 4] @a)))))

(deftest atom-set-operations
  (testing "conj, disj on sets in atoms"
    (let [a (atom #{:a :b :c})]
      (swap! a conj :d)
      (is (contains? @a :d))
      (swap! a disj :b)
      (is (not (contains? @a :b))))))

(deftest sequential-swap-stress
  (testing "100 sequential swaps on a map atom"
    (let [a (atom {:count 0})]
      (dotimes [_ 100]
        (swap! a update :count inc))
      (is (= 100 (:count @a))))))

(deftest large-map-stress
  (testing "100-key map in atom"
    (let [a (atom {})]
      (dotimes [i 100]
        (swap! a assoc (keyword (str "k" i)) i))
      (is (= 100 (count @a)))
      (is (= 0 (:k0 @a)))
      (is (= 99 (:k99 @a))))))


;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\nruntime-features-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
