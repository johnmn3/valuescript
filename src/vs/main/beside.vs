;; beside.vs — the native objects of a program's first files made while its later files are compiled (ns vs.main.beside).
;; A record's object is found by the record's bytes (aot/vs-aot.c --records: the store of batches), so any earlier request
;; for it leaves the launch's own request less to make, and one that fails or is stopped leaves it only its work. A batch
;; is a shared object the program opens: so records are asked for in batches of some size, one build at a time.
;; The process is behind `io`, a map of functions (test/vs/beside_test.vs runs the rules without one):
;;   :start! [list]       the build of a run list's records begun: a handle, or nil
;;   :ended? [handle ms]  has it ended, waiting up to ms for it
;;   :close! [handle]     an ended one put away

(ns vs.main.beside
  "Native objects of records, made beside the compile of the files after them."
  (:require [clojure.string :as str]))

(defn builder "a build over the records under root, in batches of at least `least` lines" [io root least]
  (atom {:io io :root root :least least :lines [] :n 0 :seen #{} :proc nil}))

(defn turn!
  "an ended build put away and, when none runs, the next begun if enough waits -> does one run?"
  [b]
  (let [{:keys [io root least proc]} @b]
    (when (and proc ((:ended? io) proc 0)) ((:close! io) proc) (swap! b assoc :proc nil))
    (when (and (nil? (:proc @b)) (>= (:n @b) least))
      (let [t (str "root " root "\n" (str/join (:lines @b)))]
        (swap! b assoc :lines [] :n 0 :proc ((:start! io) t))))
    (some? (:proc @b))))

(defn add! "a file's records (vs.toolchain.records file-unit's unit) to be built: its lines, and those of closures not asked for before" [b unit]
  (let [new (remove (fn [[c _]] (contains? (:seen @b) c)) (:clos unit)) t (str (str/join (map second new)) (:run unit))]
    (swap! b (fn [x] (-> x (update :seen into (map first new)) (update :lines conj t) (update :n + (count (remove (fn [l] (= l "")) (str/split-lines t)))))))
    (turn! b)))

(defn done! "no more is begun, and the one that runs waited for: two builds of one record would do it twice" [b]
  (let [{:keys [io proc]} @b]
    (when proc
      (while (not ((:ended? io) proc 1000)))
      ((:close! io) proc))
    (swap! b assoc :proc nil :lines [] :n 0)
    nil))
