;; second_caller_stream.vs — K2 fixture (e)4: the SECOND pstore caller, rt-stream-set! (program_runtime.vs:86123-86129,
;; its pstore at :86126 on pair 3261508d85821993; b1/PLANS.md:265 named it at :86076-86077 on the older pair). core.vs
;; stores a reading stream's text (slot 1), position (slot 2) and end flag (slot 3) through it (core.vs:11508-11576).
;; prog-h-read-line (core.vs:11545-11558) reads the position p, STORES the next position, then reads p again for
;; rt-ssub — the T3 shape inside the core itself: p (a box past the small ints at these offsets) is uncounted in its
;; frame across the store that lets it go. Prints three lines, each must read true.
;; (1) a StringReader made INSIDE a future's unit (strm_mk writes the unit's tag, design.md §2 P2): 20,000 read-lines,
;;     every line checked — each superseded position goes to the unit's root and lives until the unit's end.
;; (2) a StringReader made by main (tag 0): a line read before a future's unit that reads 100 more lines from the same
;;     stream, held uncounted across the unit (str's first argument), then the next line read after it.
;; (3) a StringReader made inside an OUTER future, a NESTED future reading 100 lines from it: positions go to the
;;     outermost unit's root, so the outer reader's next line (and its held one) read right.
(def text (apply str (map (fn [i] (str "line-" i "\n")) (range 20000))))
(defn read-all [] (loop [i 0 ok true] (let [l (read-line)] (if (nil? l) [i ok] (recur (inc i) (and ok (= l (str "line-" i))))))))
(defn around-a-unit []
  (let [rdr *in*]
    (str (read-line) "|" @(future (binding [*in* rdr] (dotimes [_ 100] (read-line)) "u")) "|" (read-line))))

(println (= [20000 true] @(future (with-in-str text (read-all)))))
(println (= "line-0|u|line-101" (with-in-str text (around-a-unit))))
(println (= "line-0|u|line-101" @(future (with-in-str text (around-a-unit)))))
