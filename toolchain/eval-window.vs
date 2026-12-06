(ns vs.tool.eval-window
  "eval-window rebase <out.rec> <head.rec> <shift> <p.rec> — THE -e PRINTER WINDOW's link stream (bin/vs, lane-m/fast-e;
   John 3:33 AM ET 2026-12-01: \"fix the form-number shift at its producer with a .vs tool that renumbers the form's
   records\"). A new `vs -e` expression compiles only its own forms (`compile pair w<shift>:<n>`) after a kept window of
   the printer (`(def vs-e-render <scripts/eval-render.vs>)`, form 0 of its source, compiled once); the form's records
   then carry form numbers one past the slow path's, so a trip would read `RUN-TRIP form 1` where the slow path reads
   `form 0`. This writes <out.rec> = <head.rec> byte for byte (the printer's run, r0), then <p.rec>'s records (run r1)
   with every form number less <shift> — the record stream's own encoding (boot.vs THE PAIR: tag 1 · form · kind ·
   namelen · name · nleaves · (address · len · bytes)* · modlen; tag 2 · n · (cidlen · cid · capc · argc)*; tag 0),
   as served-stream join writes a run. Paths absolute (run with `/` preopened as `/`). Exit 0; 1 when a file cannot be
   read or written or a form would fall below 0; 2 usage. No bash, no python."
  (:require [System :as System] [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as r]))

(defn- fail [msg] (binding [*out* *err*] (println (str "eval-window: " msg))) 1)

(defn- entries [recs clos shift]
  (b/join-bytes (concat (map (fn [x] (let [nm (:name x)]
                                       (b/join-bytes (concat [(b/uleb 1) (b/uleb (- (:form x) shift)) (b/uleb (:kind x)) (b/uleb (.-length nm)) nm (b/uleb (count (:leaves x)))]
                                                             (mapcat (fn [[a lb]] [(b/uleb a) (b/uleb (.-length lb)) lb]) (:leaves x))
                                                             [(b/uleb (:modlen x))]))))
                             recs)
                        [(b/uleb 2) (b/uleb (count clos))]
                        (mapcat (fn [[cid a c]] [(b/uleb (.-length cid)) cid (b/uleb a) (b/uleb c)]) clos)
                        [(b/uleb 0)])))

(defn- rebase [out head shift prec]
  (let [h (r/read-bytes head) p (r/read-bytes prec)]
    (cond
      (nil? h) (fail (str "cannot read " head))
      (nil? p) (fail (str "cannot read " prec))
      :else
      (let [[recs clos] (r/parse-prec p)]
        (if (some (fn [x] (< (:form x) shift)) recs)
          (fail (str "a record of " prec " is numbered below " shift))
          (do (r/write-bytes! out (b/join-bytes [h (entries recs clos shift)])) 0))))))

(System/exit
 (let [[verb out head shift prec & more] (vec *command-line-args*)]
   (if (and (= verb "rebase") out head shift prec (nil? more))
     (rebase out head (r/to-int shift) prec)
     (do (binding [*out* *err*] (println "usage: eval-window rebase <out.rec> <head.rec> <shift> <p.rec>")) 2))))
