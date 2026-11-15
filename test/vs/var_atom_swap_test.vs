(ns var-atom-swap-test
  "G1 Y1 (Act 1 D1-2 item 2, with item 8) — THE VAR IS AN EPHEMERAL ATOM: every write of a var's root (def, alter-var-root,
   set! of a root) is a swap / reset of the var's atom in the runtime atom domain, and alter-var-root runs f INSIDE the
   swap: f sees the root it replaces, and a lost swap re-runs f on the fresh root (no lost update). Binding frames stay
   thread-confined (item 6): set! inside binding writes this thread's frame, never the root.
   (a) races only on the mesh, whose worker init replays a program's top-level forms (l07_atom_contention.vs), so its
   mesh leg is the replay-safe program vs/wasm-threads/tests/progs/g1_y1_var_contention.vs (`vs mesh <it> --workers 2`:
   `var-final= 4000 atom-final= 4000 expected= 4000`); on `vs test` the futures share one thread and (a) cannot race.
   (b) and (c) race nothing. vs-test-timeout: 300"
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :refer [thread-future thread-join]]))

;; ── (a) concurrent alter-var-root: N workers × K increments end at N*K ─────────────────────────────────────────────────
(def counter 0)
(defn bump-k [k] (loop [i 0] (if (< i k) (do (alter-var-root #'counter inc) (recur (inc i))) i)))

(deftest a-concurrent-alter-var-root-loses-no-update
  (testing "4 futures × 2,000 (alter-var-root #'counter inc): the root ends at 8,000"
    (alter-var-root #'counter (fn [_] 0))
    (let [fs (loop [i 0 acc []] (if (< i 4) (recur (inc i) (conj acc (thread-future (fn [] (bump-k 2000))))) acc))
          ns (mapv thread-join fs)]
      (is (= [2000 2000 2000 2000] ns))
      (is (= 8000 counter) (str "a lost update: root " counter " after 8,000 increments")))))

;; ── (b) alter-var-root runs f inside the swap ───────────────────────────────────────────────────────────────────────────
(def r 5)
(def r-seen (atom nil))
(deftest b-f-sees-the-current-root
  (testing "f is applied to the root it replaces, and that root is the var's value while f runs"
    (is (= 10 (alter-var-root #'r (fn [x] (reset! r-seen [x r]) (* x 2)))))
    (is (= [5 5] @r-seen))
    (is (= 10 r))
    (is (= 13 (alter-var-root #'r + 1 2)))
    (is (= 13 r))))

(def s 0)
(def s-calls (atom 0))
(deftest b-a-lost-swap-re-runs-f
  (testing "a write landing while f runs makes the swap lose: f runs again on the fresh root, and neither write is lost"
    (let [res (alter-var-root #'s (fn [x]
                                    (when (= 1 (swap! s-calls inc))
                                      (alter-var-root #'s + 10))   ;; the competing write, while the outer f runs
                                    (+ x 1)))]
      (is (= 2 @s-calls) "f ran twice: the first swap lost to the nested write")
      (is (= 11 res))
      (is (= 11 s) "the nested +10 and the outer +1 both stand"))))

;; ── (c) def after def, set! inside binding: as before ──────────────────────────────────────────────────────────────────
(def d 1)
(def d 2)
(def ^:dynamic *b* :root)
(defn read-b [] *b*)
(deftest c-def-after-def
  (testing "a second def replaces the root; a read through the var sees it"
    (is (= 2 d))
    (is (= 2 @#'d))
    (is (= 2 (deref (var d))))))

(deftest c-set!-inside-binding-writes-the-frame
  (testing "set! inside binding writes this thread's frame; the root is untouched"
    (is (= [:frame :frame :root]
           [(binding [*b* :bound] (set! *b* :frame) *b*)
            (binding [*b* :bound] (set! *b* :frame) (read-b))
            *b*]))
    (is (= :root (alter-var-root #'*b* identity)))
    (testing "alter-var-root under a binding writes the root, the binding still answers"
      (is (= [:bound :new] [(binding [*b* :bound] (alter-var-root #'*b* (fn [_] :new)) *b*) *b*]))
      (alter-var-root #'*b* (fn [_] :root))
      (is (= :root *b*)))))

(deftest c-a-binding-on-a-worker-is-the-worker-s
  (testing "a worker's binding and set! never reach the root or the caller"
    (let [f (thread-future (fn [] (binding [*b* :w] (set! *b* :w2) *b*)))]
      (is (= :w2 (thread-join f)))
      (is (= :root *b*)))))
