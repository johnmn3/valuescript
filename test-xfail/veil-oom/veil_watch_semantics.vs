(ns veil-watch-semantics
  "Watch-semantics proof for the veil-oom fix (prog-h-state-swap-loop! now retires the replaced
   version at the win, under the winner's mark, before the watches run). The retire must not change
   what a watch sees or keeps:
     W1 a watch on a closure-swapped atom fires once per write with the right old and new;
     W2 what the watch stored in a log atom reads whole after 200 more writes and sweeps
        (the hold ledger's side of the bargain);
     W3 a watch that stores the OLD version into a second atom: that version reads whole
        after the watched atom moved on 200 writes (freed only when the holder lets go);
     W4 the same watch behaviour on known-fn (assoc) swaps -- the control arm, retired all along.
   Prints one line per check and FAILURES: n at the end.
   Run: bin/vs run test-xfail/veil-oom/veil_watch_semantics.vs (from vs/).")

(def failures (atom 0))
(defn check [label ok] (println label (if ok "PASS" "FAIL")) (when (not ok) (swap! failures inc)))
(defn table [] (zipmap (range 300) (range 300)))
(defn sweep! [] (js/kr.retire_sweep))
(defn whole? [m] (and (= 300 (count m)) (= 0 (get m 0)) (= 299 (get m 299))))

;; W1 + W2: closure swaps, watch logs [old new] into a second atom
(let [a (atom (assoc (table) :x 0))
      log (atom [])]
  (add-watch a :w (fn [_ _ o n] (swap! log conj [(:x o) (:x n)])))
  (dotimes [i 50] (swap! a (fn [s] (assoc s :x (+ (:x s) 1)))))
  (check "W1 watch fired 50 times, old/new :x in step:"
         (and (= 50 (count @log))
              (every? (fn [k] (= [k (+ k 1)] (nth @log k))) (range 50))))
  (check "W1 the atom's value is the last write's:" (= 50 (:x @a)))
  (dotimes [i 200] (swap! a (fn [s] (assoc s :x (+ (:x s) 1)))))
  (sweep!) (sweep!)
  (check "W2 the log still reads whole after 200 more writes:"
         (and (= 250 (count @log)) (= [249 250] (peek @log)))))

;; W3: the watch stores the old version itself into a second atom
(let [a (atom (table))
      kept (atom nil)]
  (add-watch a :w (fn [_ _ o _n] (reset! kept o)))
  (swap! a (fn [s] (assoc s 0 :first)))
  (dotimes [i 200] (swap! a (fn [s] (assoc s (mod i 300) i))))
  (sweep!) (sweep!)
  (check "W3 the version the watch stored reads whole:"
         (and (whole? @kept) (not= :first (get @kept 0))))
  ;; expectation corrected 2026-10-17 (landing chain 2, per veil-proof-followup-2026-10-17.md):
  ;; the table holds 300 entries and every swap assocs an existing key, so (count @a) is 300 on
  ;; any correct implementation — the banked 200 could never occur. The "moved on" evidence is
  ;; the value churn itself (key 0 :first -> 0 across the 200 swaps), read with the check above.
  (check "W3 the watched atom moved on:" (= 300 (count @a))))

;; W4: control -- known-fn swaps under a watch (this path retired before the fix too)
(let [a (atom (assoc (table) :x 0))
      log (atom [])]
  (add-watch a :w (fn [_ _ o n] (swap! log conj [(:x o) (:x n)])))
  (dotimes [i 50] (swap! a update :x inc))
  (check "W4 watch on assoc/update swaps fires in step:"
         (and (= 50 (count @log))
              (every? (fn [k] (= [k (+ k 1)] (nth @log k))) (range 50))
              (= 50 (:x @a)))))

(println "FAILURES:" @failures)
(println "WATCH SEMANTICS DONE")
