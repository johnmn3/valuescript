;; vs-test-timeout: 1800 — a program composing eve; eve_deref_test.vs measured 7.5-11.8 min for one at one worker on a 4-core box
(ns eve-list-atom-test
  "eve's lists: the walk that names what a longer or shorter list leaves behind, and a list in an eve atom.
   vs.list/collect-retire-diff-offsets steps down the longer list first, in a fn that closes over the slab and recurs to
   its own head. program_runtime.vs clolift gave such a recur's values to what the fn closes over (closure_recur_test.vs);
   of the 2,867 closures in records/ this one was the only one with that shape."
  (:require [clojure.test :refer [deftest is]]
            [vs.atom :as ea]
            [vs.list :as el]))

(defn in-a-swap
  "what f answers, called inside a swap! of an eve atom of its own: eve builds its lists there and refuses to elsewhere"
  [f]
  (let [a (ea/atom nil) got (atom nil)]
    (swap! a (fn [_] (reset! got (f)) nil))
    @got))

(deftest the-walk-between-two-lists-that-share-a-chain
  (let [[one two fewer same other longer none]
        (in-a-swap
          (fn []
            (let [l3 (el/eve-list [1 2 3]) l5 (conj (conj l3 0) -1)
                  left (fn [old new] (count (el/collect-retire-diff-offsets old new)))]
              [(left l3 (conj l3 0)) (left l3 l5) (left l5 l3) (left l3 l3) (left l5 (el/eve-list [7 8]))
               (left l3 (el/eve-list [7 8 9 10])) (left l3 nil)])))]
    (is (= 1 one) "one cell more shares the old chain: only the old header is left")
    (is (= 1 two) "two cells more")
    (is (= 3 fewer) "two cells fewer: they and the header")
    (is (= 1 same))
    (is (= 6 other) "nothing shared")
    (is (= 4 longer) "nothing shared, and the new one longer")
    (is (= 4 none) "no list at all")))

(deftest a-list-that-grows
  (let [a (ea/atom (list 1 2 3))]
    (swap! a conj 0)
    (is (= '(0 1 2 3) @a) "one more")
    (dotimes [i 40] (swap! a conj i))
    (is (= (concat (reverse (range 40)) [0 1 2 3]) @a) "forty more, one at a time")
    (swap! a (fn [l] (into l [:x :y :z])))
    (is (= [:z :y :x 39 38] (take 5 @a)) "three in one swap")
    (is (= 47 (count @a)))))

(deftest a-list-that-shrinks-and-grows-again
  (let [a (ea/atom (apply list (range 30)))]
    (dotimes [_ 10] (swap! a rest))
    (is (= (range 10 30) @a))
    (dotimes [i 25] (swap! a conj [i {:n i}]))
    (is (= (concat (map (fn [i] [i {:n i}]) (range 24 -1 -1)) (range 10 30)) @a))
    (reset! a (list :other))
    (is (= '(:other) @a))
    (swap! a conj :more)
    (is (= '(:more :other) @a))))
