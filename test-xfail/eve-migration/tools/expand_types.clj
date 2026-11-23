;; expand_types.clj — EM4's measurement vehicle, step 2: eve's type macros expanded on the JVM with VS's eve.types.
;;
;; VS cannot expand eve's type macros on this base: a namespace-local macro named deftype is refused (F1, analyzer.vs's
;; reserved-name rule) and the macro evaluator keeps no macro-time atom (F2). Both are held by EM4's suite-first
;; dispatch. So that the realization behind them (types/vs, eve.core over protocols, the codec) can be measured on VS
;; meanwhile, this script loads the namespaces on a JVM whose eve.types is VS's (adapters/types/vs, copied in as
;; eve/types.clj by mktree.sh) and whose eve.core is coll/protocols, records every expansion of eve's type macros as
;; it is made, and writes each source file back with each macro form replaced by its expansion's text. VS then
;; compiles the result. It is a probe: nothing it writes is shipped, and a reading taken over its tree says so.
;;
;; usage (mktree.sh runs it): clojure -Sdeps '{:paths [<roots>]}' -M expand_types.clj <src-dir> <ns> ...
(ns expand-types
    (:require [clojure.string :as str]
              [clojure.walk :as walk]))

(def src-dir (first *command-line-args*))
(def namespaces (map symbol (rest *command-line-args*)))

(def macro-vars
     "eve's type macros: their expansion runs eve.types at expansion time."
     '[eve.deftype-proto.macros/deftype eve.deftype-proto.macros/host-deftype
       eve.deftype-proto.macros/register-eve-type!
       eve.deftype/eve-deftype eve.deftype/deftype eve.deftype/eve-extend-type eve.deftype/extend-host-vectors])

(def recorded (atom {}))   ;; [file line column] -> expansion

(require 'eve.deftype-proto.macros 'eve.deftype)
(doseq [v macro-vars]
       (let [var (resolve v)
             f @var]
            (alter-var-root var (fn [_]
                                    (fn [form env & args]
                                        (let [r (apply f form env args)
                                              {:keys [line column]} (meta form)]
                                             (when (and line *file*)
                                                   (swap! recorded assoc [*file* line column] r))
                                             r))))
            (.setMacro ^clojure.lang.Var var)))

(doseq [n namespaces] (require n))

(def reader-meta #{:line :column :end-line :end-column :file :source})

(defn- strip-meta
       "x with the reader's position keys taken from the metadata of every form in it (the rest kept: :tag, the field
   hints, ^:mutable)."
       [x]
       (walk/prewalk (fn [f]
                         (if (instance? clojure.lang.IObj f)
                             (let [m (apply dissoc (meta f) reader-meta)]
                                  (with-meta f (when (seq m) m)))
                             f))
                     x))

(defn- form-end
       "The index just past the form that starts at index i of text s (a list, vector, map or set): brackets matched over
   strings, character literals and comments."
       [^String s i]
       (loop [j i depth 0]
             (let [c (.charAt s j)]
                  (cond
                   (= c \") (recur (loop [k (inc j)]
                                         (let [d (.charAt s k)]
                                              (cond (= d \\) (recur (+ k 2))
                                                    (= d \") (inc k)
                                                    :else (recur (inc k)))))
                                   depth)
                   (= c \\) (recur (+ j 2) depth)
                   (= c \;) (recur (let [k (.indexOf s "\n" (int j))] (if (neg? k) (count s) k)) depth)
                   (#{\( \[ \{} c) (recur (inc j) (inc depth))
                   (#{\) \] \}} c) (if (= 1 depth) (inc j) (recur (inc j) (dec depth)))
                   :else (recur (inc j) depth)))))

(defn- line-starts [^String s]
       (vec (cons 0 (keep-indexed (fn [i c] (when (= c \newline) (inc i))) s))))

(defn- printed [x]
       (binding [*print-meta* true *print-length* nil *print-level* nil *print-namespace-maps* false]
                (pr-str (strip-meta x))))

(defn rewrite-file
      "file's text with each recorded macro form (outermost first, so one inside another is replaced with it) replaced by
   its expansion."
      [file entries]
      (let [path (str src-dir "/" file)
            s (slurp path)
            starts (line-starts s)
            spans (->> entries
                       (map (fn [[[_ line col] exp]]
                                (let [i (+ (nth starts (dec line)) (dec col))]
                                     (assert (= \( (.charAt ^String s i)) (str file ":" line ":" col " is not a form"))
                                     [i (form-end s i) exp])))
                       (sort-by first))
            outer (reduce (fn [acc [i e :as sp]]
                              (if (and (seq acc) (< i (second (peek acc)))) acc (conj acc sp)))
                          [] spans)
            out (loop [pos 0 [[i e exp] & more] outer sb (StringBuilder.)]
                      (if i
                          (recur e more (doto sb (.append (subs s pos i)) (.append (printed exp))))
                          (str (.append sb (subs s pos)))))]
           (spit path out)
           (count outer)))

(doseq [[file entries] (group-by (comp first key) @recorded)]
       (when (.exists (java.io.File. (str src-dir "/" file)))
             (println "expanded" (rewrite-file file entries) "forms in" file)))
(println "recorded" (count @recorded) "expansions")
(shutdown-agents)
