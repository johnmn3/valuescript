(ns l04-c14-foreign-page-free-mesh
  "L04 C14 (mesh leg): a retired block on a page another thread owns is freed by
   the sweep through that page's return queue, never by a foreign bitmap write.
   Worker B builds the atom's version (allocating on B's pages); main pins, B
   swaps, main unpins, main's sweep frees. The sweep must free exactly the retired
   count (three epoch increments, so the margin has cleared whichever epoch the
   foreign swap stamped), drop no entry as stale, refuse nothing, and the class-15
   audit must show no tiling violation. Open (named for L05/L03): the owner-drain
   itself -- that each foreign block went through its page's return queue rather
   than a foreign bitmap write -- needs a .vs-reachable page-owner / queue-depth
   row (`prog:vs.core/rt-kstat-page-owner` is exported by L02 but core.vs has no
   `js/kr.page_owner` body), so this program asserts its consequences only.
   The retire half of the contract; the producer half (free_block_off's owner
   routing) landed in L03. Runs under L05's harness once a worker-side atom read
   is constructible; cannot run on the single-thread legs. The single-thread half
   is C2's reclaim (swept == retired, refused 0) -- every page is the one thread's.
   NOTE: replay-safe -- during worker init replay all joins return the dummy 0;
   the program then prints DUMMY (the harness reads the LAST printed line, which
   is main's real run)."
  (:require [vs.thread :refer [thread-future thread-join]]))

(def a (atom {:seed 0}))

(defn- cnt [] (js/kr.retire_counters))

(let [built (thread-join
             (thread-future
              (fn []
                (reset! a (zipmap (range 100) (range 100)))
                :built)))]
  (if (not= built :built)
    (println "foreign-page-free-mesh: DUMMY")
    (let [c0 (cnt)
          e (js/kr.retire_begin_read)
          swapped (thread-join
                   (thread-future
                    (fn []
                      (swap! a assoc :k :v)
                      :swapped)))]
      (if (not= swapped :swapped)
        (println "foreign-page-free-mesh: DUMMY")
        (do
          (js/kr.retire_end_read e)
          (js/kr.retire_epoch_inc)
          (js/kr.retire_epoch_inc)
          (js/kr.retire_epoch_inc)
          (let [r1 (- (nth (cnt) 1) (nth c0 1))
                freed (js/kr.retire_sweep)
                c1 (cnt)
                stale (- (nth c1 4) (nth c0 4))
                refused (- (nth c1 9) (nth c0 9))
                tiling (nth (js/kr.alloc_c15_audit) 8)]
            (if (and (pos? r1) (= r1 freed) (= 0 stale) (= 0 refused) (= 0 tiling))
              (println "foreign-page-free-mesh: PASS")
              (println "foreign-page-free-mesh: FAIL retired" r1 "freed" freed
                       "stale" stale "refused" refused "tiling" tiling))))))))
