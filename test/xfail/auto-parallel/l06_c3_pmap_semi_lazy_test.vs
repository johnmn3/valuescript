;; gaps: APF-4 · constraints: C3
;;
;; C3: pmap is Clojure's semi-lazy parallel map (clojure.core/pmap: "semi-lazy in that the parallel computation stays
;; ahead of the consumption, but doesn't realize the entire result unless required"): (pmap f coll) answers a lazy seq,
;; realizes in chunks ahead of consumption with Clojure's own lookahead -- (+ 2 W) chunk futures in flight, W the pool
;; size (clojure.core/pmap: `n (+ 2 (.. Runtime getRuntime availableProcessors))`; the ruling of 2026-10-13 late, M1 of
;; the round-1 audit, restating C3's "one ahead", which capped pmap at two outstanding futures) -- so (take 5 (pmap f
;; (range))) terminates having run f on at most (+ 2 W) 1024-chunks (m-auto-par-chunk-size; 3 chunks on one
;; thread; Clojure's n counts element futures, this n chunk futures, and C3's 2048 bound is dropped, not min-ed: the window
;; is the bound),
;; nothing runs until the seq is realized (Clojure's pmap is inert until realized), elements come in input order, and
;; (pmap f c1 c2 …) maps the colls in step.
;; The pinned VSv2 contract: vs/test/vs/fin_u6_semantics_test.vs:61-67 (its header: "an infinite coll was realized
;; whole (out of memory)" is the measured regression it pins against). VSv1's eager vector (1b37d45e:thread.js:1202-1335)
;; is NOT the contract (master plan section 2 rule 5: Clojure's wins).
;;
;; (L06 round 3: the file now requires l06-par-stats for the exact-window pin, so on a builder without the counters' rows
;; (chain10) it no longer compiles, as l06_c4 does not; the paragraph below is the pre-pin measurement.)
;; On the committed builder (chain10, measured 2026-10-13 11:55 PM ET): FAIL (10 passed, 1 failed) -- the inert-until-
;; realized pin: chain10's semi-lazy prog-h-lzpmap (the regression triage's, abc7555e6) spawns its first chunk at call
;; time; the window engine (prog-h-lzpmap-fill) is in L06's core.vs. The other ten assertions are green there. Green on a
;; builder carrying L06's engine; then moves to vs/test/vs/auto-parallel/ beside fin_u6's pin.
(ns l06-c3-pmap-semi-lazy-test
  (:require [clojure.test :refer [deftest is testing]]
            [l06-par-stats :refer [l06-par-stats l06-par-reset!]]))

(deftest l06-c3-pmap-is-a-lazy-seq
  (is (seq? (pmap inc [1])))
  (is (= [2 3 4] (vec (pmap inc [1 2 3]))))
  (is (= [5 7 9] (vec (pmap + [1 2 3] [4 5 6]))))
  (is (= [12 15] (vec (pmap + [1 2] [4 5] [7 8])))))

(deftest l06-c3-pmap-infinite-terminates
  (is (= 1 (first (take 2 (pmap inc (range))))))
  (is (= [0 1 2 3 4] (vec (take 5 (pmap identity (range)))))))

(deftest l06-c3-pmap-realizes-ahead-by-chunks
  ;; the delivered chunk plus the window ahead: (+ 2 W) chunks in flight, Clojure's lookahead ("stays ahead")
  (let [n (atom 0)]
    (doall (take 5 (pmap (fn [x] (swap! n inc) x) (range))))
    (is (<= 5 @n (* 1024 (+ 2 (available-processors)))))))

;; the EXACT lower bound of the window (L06 round 2 audit M-2): the upper-bound deftest above passes a one-ahead lookahead
;; too. `prog-h-par-stat! 0` is bumped on main at each spawn (hostless and on the mesh alike), so realizing the first element
;; of a pmap over more chunks than the window spawns exactly (+ 2 W) chunk futures: 3 at W = 1 (measured by the round-2 audit, 2026-10-14,
;; through a member link over chain15's gen2), N + 2 under the mesh's --workers N. The coll has at least (+ 4 W) chunks.
(deftest l06-c3-pmap-window-is-exactly-two-plus-workers
  (let [w (available-processors)
        coll (range (max 10240 (* 1024 (+ 4 w))))]
    (l06-par-reset!)
    (is (= 1 (first (pmap inc coll))))
    (is (= (+ 2 w) (first (l06-par-stats))))))

(deftest l06-c3-pmap-is-inert-until-realized
  ;; Clojure's pmap does nothing until the seq is realized (lazy futures over a lazy map): making the seq runs f zero
  ;; times; the first realization runs the window
  (let [n (atom 0)
        s (pmap (fn [x] (swap! n inc) x) [1 2 3])]
    (is (= 0 @n))
    (is (= [1 2 3] (vec s)))
    (is (= 3 @n))))

(deftest l06-c3-pmap-order
  (is (= (vec (range 1 3001)) (vec (pmap inc (range 3000))))))
