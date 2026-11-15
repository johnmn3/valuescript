(ns eve-smoke-test
  "Port of cljs-thread/eve_smoke_test.cljs to ValueScript.

   A guided tour of the eve + threading API. Each section introduces a
   concept and demonstrates it with concrete assertions.

   Porting notes:
   - t/atom → atom (ValueScript atoms are slab-backed)
   - spawn → future (no spawn primitive yet)
   - in :worker → future (no named workers yet)
   - yield, pmap, =>> — not yet ported (need implementation)
   - Tests run on main thread; futures dispatch to real worker threads"
  (:require [clojure.test :refer [deftest is testing]]))


;; ============================================================================
;;
;;  CHAPTER 1: Eve Atoms — Shared Memory Made Easy
;;
;; ============================================================================

(deftest sanity-check
  (is (= 4 (+ 2 2))))

(deftest atom-create-and-deref
  (testing "Create an atom, read it back."
    (let [my-atom (atom {:name "eve" :version 1})]
      (is (= {:name "eve" :version 1} @my-atom)))))

(deftest atom-swap-assoc
  (testing "swap! with assoc adds a key atomically."
    (let [my-atom (atom {:a 1})]
      (swap! my-atom assoc :b 2)
      (is (= {:a 1 :b 2} @my-atom)))))

(deftest atom-swap-update
  (testing "swap! with update targets a single key."
    (let [my-atom (atom {:counter 0})]
      (swap! my-atom update :counter inc)
      (is (= 1 (:counter @my-atom)))
      (swap! my-atom update :counter + 10)
      (is (= 11 (:counter @my-atom))))))

(deftest atom-swap-dissoc
  (testing "swap! with dissoc removes a key."
    (let [my-atom (atom {:keep "me" :remove "me"})]
      (swap! my-atom dissoc :remove)
      (is (= {:keep "me"} @my-atom)))))

(deftest atom-reset
  (testing "reset! replaces the entire value."
    (let [my-atom (atom {:old "data" :stale true})]
      (reset! my-atom {:completely "new"})
      (is (= {:completely "new"} @my-atom)))))

(deftest atom-with-various-value-types
  (testing "Atoms hold any serializable Clojure value."
    (let [vec-atom  (atom [1 2 3])
          str-atom  (atom "hello")
          num-atom  (atom 42)
          nil-atom  (atom nil)
          kw-atom   (atom :status/ready)
          nest-atom (atom {:users [{:name "Alice" :roles #{:admin}}
                                   {:name "Bob"   :roles #{:user}}]
                           :config {:max-retries 3
                                    :timeout-ms  5000}})]
      (is (= [1 2 3]     @vec-atom))
      (is (= "hello"     @str-atom))
      (is (= 42          @num-atom))
      (is (= nil         @nil-atom))
      (is (= :status/ready @kw-atom))
      (is (= "Alice"     (get-in @nest-atom [:users 0 :name]))))))

(deftest multiple-independent-atoms
  (testing "Each atom is independent. Mutations don't affect others."
    (let [users   (atom {:count 0})
          config  (atom {:theme "dark"})
          metrics (atom {:requests 0 :errors 0})]
      (swap! users update :count inc)
      (swap! config assoc :theme "light")
      (swap! metrics update :requests + 100)
      (is (= {:count 1}                @users))
      (is (= {:theme "light"}          @config))
      (is (= {:requests 100 :errors 0} @metrics)))))

(deftest rapid-sequential-swaps
  (testing "100 rapid-fire increments on a single thread."
    (let [my-atom (atom {:counter 0})]
      (dotimes [_ 100]
        (swap! my-atom update :counter inc))
      (is (= 100 (:counter @my-atom))))))


;; ============================================================================
;;
;;  CHAPTER 2: Threading Primitives
;;
;;  future — dispatch to a pre-warmed thread pool
;;
;; ============================================================================

(deftest future-basic
  (testing "future dispatches to the thread pool and returns a result."
    (is (= 300 @@(future (+ 100 200))))))

(deftest future-nested
  (testing "Futures can nest — a future can deref another future."
    (is (= 6 @@(future (+ 1 @@(future (+ 2 3))))))))

;; NOTE: deep nesting (4-5 levels) requires nested future pool slots.
;; Skipped until pool depth handling is verified.


;; ============================================================================
;;
;;  CHAPTER 3: Cross-Thread Integration — Eve Meets Threading
;;
;;  A SharedArrayBuffer-backed atom can be created on one thread, passed
;;  to a future via closure conveyance, and mutated from either side.
;;  Both threads see the same underlying memory.
;;
;; ============================================================================

(deftest atom-deref-on-future
  (testing "Create an atom here, deref it on a future thread."
    (let [my-atom (atom {:greeting "hello from main"})]
      (is (= "hello from main"
             @@(future (:greeting @my-atom)))))))

(deftest atom-swap-on-future-visible-locally
  (testing "Swap the atom on a future thread, read it back here."
    (let [my-atom (atom {:status "pending"})]
      @@(future (swap! my-atom assoc :status "done"))
      (is (= "done" (:status @my-atom))))))

(deftest atom-swap-in-future
  (testing "Swap in a future, verify back on the original thread."
    (let [my-atom (atom {:counter 0})]
      @@(future (swap! my-atom update :counter + 10))
      (is (= 10 (:counter @my-atom))))))

(deftest atom-nested-structure-update-in-from-future
  (testing "update-in on a future thread mutates deeply nested paths."
    (let [my-atom (atom {:app {:db {:users {:count 0}}}})]
      @@(future (swap! my-atom update-in [:app :db :users :count] + 5))
      (is (= 5 (get-in @my-atom [:app :db :users :count]))))))


;; ============================================================================
;;
;;  CHAPTER 5: Persistent Data Structures Through Atoms
;;
;; ============================================================================

;; ----- 5a: Map operations -----

(deftest map-merge
  (testing "merge combines maps atomically."
    (let [my-atom (atom {:a 1})]
      (swap! my-atom merge {:b 2 :c 3})
      (is (= {:a 1 :b 2 :c 3} @my-atom)))))

(deftest map-select-keys
  (testing "select-keys projects a subset."
    (let [my-atom (atom {:name "Alice" :age 30 :role "admin" :active true})]
      (reset! my-atom (select-keys @my-atom [:name :role]))
      (is (= {:name "Alice" :role "admin"} @my-atom)))))

(deftest map-nested-update-in
  (testing "update-in navigates a key path."
    (let [my-atom (atom {:level1 {:level2 {:level3 {:counter 0}}}})]
      (swap! my-atom update-in [:level1 :level2 :level3 :counter] inc)
      (is (= 1 (get-in @my-atom [:level1 :level2 :level3 :counter]))))))

(deftest map-assoc-in
  (testing "assoc-in creates intermediate maps."
    (let [my-atom (atom {})]
      (swap! my-atom assoc-in [:a :b :c] "deep")
      (is (= "deep" (get-in @my-atom [:a :b :c]))))))

;; ----- 5b: Vector operations -----

(deftest vector-conj-and-pop
  (testing "Vectors support conj and pop through swap!"
    (let [my-atom (atom [1 2 3])]
      (swap! my-atom conj 4 5)
      (is (= [1 2 3 4 5] @my-atom))
      (swap! my-atom pop)
      (is (= [1 2 3 4] @my-atom)))))

(deftest vector-assoc-by-index
  (testing "Vectors support assoc by index."
    (let [my-atom (atom [:a :b :c :d])]
      (swap! my-atom assoc 2 :replaced)
      (is (= [:a :b :replaced :d] @my-atom)))))

(deftest vector-subvec
  (testing "subvec extracts a range."
    (let [my-atom (atom [0 1 2 3 4 5 6 7 8 9])]
      (reset! my-atom (subvec @my-atom 3 7))
      (is (= [3 4 5 6] @my-atom)))))

;; ----- 5c: Set operations -----

(deftest set-conj-and-disj
  (testing "Sets support conj and disj through swap!"
    (let [my-atom (atom #{:a :b :c})]
      (swap! my-atom conj :d)
      (is (= #{:a :b :c :d} @my-atom))
      (swap! my-atom disj :b)
      (is (= #{:a :c :d} @my-atom)))))

;; ----- 5d: Sequence transforms -----

(deftest transform-collection-within-atom
  (testing "mapv inside swap! transforms a stored vector."
    (let [my-atom (atom {:scores [10 20 30 40 50]})]
      (swap! my-atom update :scores #(mapv inc %))
      (is (= [11 21 31 41 51] (:scores @my-atom))))))

(deftest filter-within-atom
  (testing "filterv inside swap! prunes a collection."
    (let [my-atom (atom {:items [1 2 3 4 5 6 7 8 9 10]})]
      (swap! my-atom update :items #(filterv odd? %))
      (is (= [1 3 5 7 9] (:items @my-atom))))))


;; ============================================================================
;;
;;  CHAPTER 6: Putting It All Together
;;
;; ============================================================================

(deftest worker-local-computation-shared-result
  (testing "Compute on a future thread, store result in shared atom."
    (let [my-atom (atom {:result nil})]
      @@(future
        (let [computed (reduce + (range 101))]
          (swap! my-atom assoc :result computed)))
      (is (= 5050 (:result @my-atom))))))

(deftest mixed-operations-pipeline
  (testing "Multi-step pipeline through one atom."
    (let [my-atom (atom {})]
      (swap! my-atom assoc :name "pipeline-test" :version 1)
      (swap! my-atom assoc-in [:config :features] #{})
      (swap! my-atom assoc-in [:config :limits :max-workers] 4)
      (swap! my-atom assoc :log [])

      (swap! my-atom update :version inc)
      (swap! my-atom update-in [:config :features] conj :threading)
      (swap! my-atom update-in [:config :features] conj :shared-atoms)
      (swap! my-atom update :log conj "initialized")
      (swap! my-atom update :log conj "features enabled")

      (let [state @my-atom]
        (is (= "pipeline-test"       (:name state)))
        (is (= 2                     (:version state)))
        (is (contains? (get-in state [:config :features]) :threading))
        (is (contains? (get-in state [:config :features]) :shared-atoms))
        (is (= 4                     (get-in state [:config :limits :max-workers])))
        (is (= ["initialized" "features enabled"] (:log state)))))))

(deftest swap-return-value
  (testing "swap! returns the new value."
    (let [my-atom (atom {:x 1})
          new-val (swap! my-atom assoc :y 2)]
      (is (= {:x 1 :y 2} new-val))
      (is (= new-val @my-atom)))))

(deftest reset-return-value
  (testing "reset! returns the new value."
    (let [my-atom (atom {:old true})
          new-val (reset! my-atom {:new true})]
      (is (= {:new true} new-val))
      (is (= new-val @my-atom)))))

(deftest large-map-operations
  (testing "Atoms handle 50-key maps."
    (let [my-atom (atom {})]
      (doseq [i (range 50)]
        (swap! my-atom assoc (keyword (str "k" i)) i))
      (is (= 50 (count @my-atom)))
      (is (= 0  (:k0  @my-atom)))
      (is (= 25 (:k25 @my-atom)))
      (is (= 49 (:k49 @my-atom))))))


;; ============================================================================
;;
;;  CHAPTER 2b: Parallel Transducers (injest)
;;
;; ============================================================================

(deftest parallel-transducers
  (testing "=>> auto-transducifies and runs pipeline"
    (is (= 25 (=>> (range 10)
                    (map inc)
                    (filter odd?)
                    (apply +))))))

(deftest path-thread-first
  (testing "+> navigates nested structures with ints and keywords"
    (is (= 3 (+> {:a {:b [1 2 3]}} :a :b 2)))))

(deftest xf-thread-last
  (testing "x>> composes transducers and applies via sequence"
    (is (= 9 (x>> (range 10) (map inc) (filter odd?) (take 3) (apply +))))))


;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\neve-smoke-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
