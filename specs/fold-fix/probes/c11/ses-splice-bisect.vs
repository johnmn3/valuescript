(in-ns 'vs.macros)
;;;;
(declare -acc-into -acc-push -acc0 -acc1 -acc2 -fnth -kw -list2 -list3 -list4 -make-list -make-map -make-vector -sym -tail-of -throw-err -truthy? -vec2 defn-cond-body defn-meta-entries defn-strip-doc-meta defn-strip-trail-meta one-or-do)
;;;;
(defn defn-name-meta [name bodies]
  (let [n    (vs.form-runtime/formCount bodies)
        doc  (if (and (> n 0) (analyzer-string? (-fnth bodies 0))) (-fnth bodies 0) nil)
        i1   (if (nil? doc) 0 1)
        lead (if (and (> n i1) (form-map? (-fnth bodies i1))) (-fnth bodies i1) nil)
        i2   (if (nil? lead) i1 (+ i1 1))
        r    (-tail-of bodies i2)
        rn   (vs.form-runtime/formCount r)
        head (if (> rn 0) (-fnth r 0) nil)
        multi? (vs.form-runtime/isList head)
        trail (if (and multi? (> rn 1) (form-map? (-fnth r (- rn 1)))) (-fnth r (- rn 1)) nil)
        arities (if (nil? trail) r (-make-vector (loop [j 0 a (-acc0)] (if (< j (- rn 1)) (recur (+ j 1) (-acc-push a (-fnth r j))) a))))
        sigs (if multi?
               (loop [j 0 a (-acc0)] (if (< j (vs.form-runtime/formCount arities)) (recur (+ j 1) (-acc-push a (-fnth (-fnth arities j) 0))) a))
               (if (vs.form-runtime/isVector head) (-acc1 head) (-acc0)))
        pieces (let [ps0 (-acc0)
                     ps1 (if (nil? doc) ps0 (-acc-push ps0 (-make-map (-vec2 (-kw "doc") doc))))
                     ps2 (if (nil? lead) ps1 (-acc-push ps1 lead))
                     ps3 (-acc-push ps2 (-make-map (-vec2 (-kw "arglists")
                                                          (-list2 (-sym "quote") (-make-vector sigs)))))
                     ps4 (if (nil? trail) ps3 (-acc-push ps3 trail))]
                 (-make-vector ps4))]
    ;; THE SOURCE'S NAME IS NOT WRITTEN (C11 unit 7, 2026-11-23): the meta goes on a FRESH symbol of the same name, the
    ;; source name's own reader meta copied under it first, and the expansion is written with that one. Attaching onto
    ;; the source's symbol put {:arglists …} on the defn FORM the analyzer had already noted (agg-note-def!), so every
    ;; defn read afterwards as one written with name metadata — macros.vs -agg-splice-spine-ok? refused it as a stage, and
    ;; no stage spliced at a real site. MEASURED in THE SESSION on the :redef dev image of CP17's records: (defn q2 [x] x)
    ;; read nil name meta before expand-defn and ({:arglists ([x])}) after; the agg-defs entry of (defn rowr [r] …)
    ;; carried it and KEPT its site, the same entry with the read form SPLICED (specs/fold-fix/probes/c11/spl2.vs:
    ;; 1,201 B a row against 49 for pre-built pairs).
    (let [own (vs.core/rt-reader-meta-form name)
          nm (vs.reader-host/sym (reader-symbol-name name) (reader-symbol-ns name))]
      (if (if (-truthy? own) (form-map? own) false) (vs.reader/__vs-attachMeta nm own) nil)
      (vs.reader/__vs-attachMeta nm (-make-map (defn-meta-entries pieces)))
      nm)))
;;;;
(defn defn-core [name bodies]
  (let [b    (defn-strip-doc-meta bodies)
        head (-fnth b 0)]
    (if (vs.form-runtime/isVector head)
      (let [body (defn-cond-body (-tail-of b 1))
            nm (defn-name-meta name bodies)]
        (-list3 (-sym "def") nm
          (-list4 (-sym "fn") nm head
                                     (one-or-do body))))
      (if (vs.form-runtime/isList head)
        (let [nm (defn-name-meta name bodies)]
            (-list3 (-sym "def") nm
              (-make-list (-acc-into (-acc2 (-sym "fn") nm) (defn-strip-trail-meta b)))))
        (-throw-err "defn expects parameter vector or arity list")))))
;;;;
(in-ns 'vs.macros)
;;;;
(declare -agg-kind-is? -fnth)
;;;;
(defn- -agg-barrier-interval-ok? [entries g-root root-idx]
  (let [n (vs.form-runtime/formCount entries)]
    (loop [i 0]
      (if (< i n)
        (let [e (-fnth entries i)
              r (-fnth e 1)
              k (-fnth e 4)]
          (if (and (> r g-root) (< r root-idx)
                   (or (-agg-kind-is? k "shift") (-agg-kind-is? k "macro")))
            false
            (recur (+ i 1))))
        true))))
;;;;
(in-ns 'vs.analyzer)
;;;;
(declare agg-defs agg-census agg-root-count agg-census-walk agg-vec-append agg-defn-expansion? f6-direct-def-ent make-vector reader-accum-new)
;;;;
(defn agg-census-expansion? [form ns]
  (if (form-list? form)
    (if (> (form-count form) 2)
      (let [nmf (form-nth form 1)]
        (if (reader-symbol? nmf)
          (let [e (f6-direct-def-ent (if (nil? (deref agg-defs)) (make-vector (reader-accum-new)) (deref agg-defs))
                                     (str (vs.analyzer-scope/nsc-name ns) "/" (reader-symbol-name nmf)))]
            (if (nil? e) false (if (nil? (form-nth e 1)) false (agg-defn-expansion? (form-nth e 1) form))))
          false))
      false)
    false))
;;;;
(defn agg-census-root! [form ns]
  (let [ridx (deref agg-root-count)
        walked (if (agg-census-expansion? form ns)
                 (make-vector (reader-accum-new))
                 (agg-census-walk form ns ridx 0 (make-vector (reader-accum-new))))
        cur (deref agg-census)
        n (form-count walked)]
    (reset! agg-census
            (loop [i 0
                   a (if (nil? cur) (make-vector (reader-accum-new)) cur)]
              (if (< i n) (recur (+ i 1) (agg-vec-append a (form-nth walked i))) a)))
    (reset! agg-root-count (+ ridx 1))
    nil))
;;;;
(ns tl2 (:require [clojure.string :as str]))
;;;;
(defn parse-tenths [s]
  (let [neg (= (first s) \-)
        s (if neg (subs s 1) s)
        dot (str/index-of s ".")
        v (+ (* 10 (parse-long (subs s 0 dot))) (parse-long (subs s (inc dot))))]
    (if neg (- v) v)))
;;;;
(defn parse-line [line]
  (let [i (str/index-of line ";")]
    [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
;;;;
(defn add-row [acc [name t]]
  (if-let [s (get acc name)]
    (assoc! acc name [(min t (nth s 0)) (+ (nth s 1) t) (max t (nth s 2)) (inc (nth s 3))])
    (assoc! acc name [t t t 1])))
;;;;
(defn fold-chunk [lines]
  (persistent! (reduce add-row (transient {}) (map parse-line lines))))
;;;;
(defn rowr [r] [(nth r 0) (nth r 1)])
;;;;
(defn fold-rowr [rows] (persistent! (reduce add-row (transient {}) (map rowr rows))))
;;;;
(defn pa [line] (let [i (str/index-of line ";")] [(subs line 0 i) 1]))
;;;;
(defn fold-pa [lines] (persistent! (reduce add-row (transient {}) (map pa lines))))
;;;;
(defn pb [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-long (subs line (inc i)))]))
;;;;
(defn fold-pb [lines] (persistent! (reduce add-row (transient {}) (map pb lines))))
;;;;
(defn pc [line] (let [i (str/index-of line ";")] [(subs line 0 i) (parse-tenths (subs line (inc i)))]))
;;;;
(defn fold-pc [lines] (persistent! (reduce add-row (transient {}) (map pc lines))))
;;;;
(defn pd [line] [(subs line 0 1) (parse-tenths line)])
;;;;
(defn fold-pd [lines] (persistent! (reduce add-row (transient {}) (map pd lines))))
;;;;
(in-ns 'vs.analyzer)
;;;;
(declare agg-defs)
;;;;
(let [d @agg-defs] (loop [i 0 acc "DEFS"] (if (< i (form-count d)) (recur (inc i) (str acc " " (form-nth (form-nth d i) 0))) acc)))
