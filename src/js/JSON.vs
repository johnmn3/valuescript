(ns js.JSON
  "js.JSON — JavaScript's JSON.parse and JSON.stringify (CLJSJ; docs/cljs-compat/design.md §5) over vs.cljs.json's
   codec. parse builds JavaScript values: objects become Object boxes (keys in text order), arrays fresh arrays.
   stringify writes JavaScript values — boxes by their own enumerable properties in insertion order, arrays,
   strings, numbers (NaN and the infinities as null), booleans, null; a function or undefined property is skipped,
   as JavaScript skips it; a CLJS map is written by its keys (CLJS code converts with clj->js first). A reviver or a
   replacer function is not served (recorded); an indent argument is." {:vs/lang true}
  (:require [vs.cljs :as j]
            [vs.cljs.json :as json]))

(defn parse [s]
  (json/read-str (j/to-str s) (fn [pairs] (j/make-object pairs)) (fn [v] (j/array-of v))))

(declare write-js)

(defn- indent-str [k ind] (apply str (repeat (* k (count ind)) " ")))

(defn- write-entries [entries open close ind depth out]
  (if (empty? entries)
    (conj out open close)
    (let [nl (if (= ind "") "" "\n")
          pad (if (= ind "") "" (apply str (repeat (inc depth) ind)))
          pad0 (if (= ind "") "" (apply str (repeat depth ind)))]
      (loop [es entries out (conj out open) first? true]
        (if (empty? es)
          (conj out nl pad0 close)
          (let [e (first es)
                out (conj out (if first? "" ",") nl pad)
                out (if (nil? (nth e 0)) out (conj out (json/quote-str (nth e 0)) (if (= ind "") ":" ": ")))]
            (recur (rest es) (write-js (nth e 1) ind (inc depth) out) false)))))))

(defn- skip? [v] (or (fn? v) (and (map? v) (fn? (get v :vs-call)))))

(defn write-js [x ind depth out]
  (cond
    (nil? x) (conj out "null")
    (boolean? x) (conj out (if x "true" "false"))
    (number? x) (conj out (json/number-str x))
    (or (string? x) (keyword? x)) (conj out (json/quote-str (if (keyword? x) (name x) x)))
    (vector? x) (write-entries (map (fn [v] [nil (if (skip? v) nil v)]) x) "[" "]" ind depth out)
    (j/box? x) (let [f (j/find-method x "toJSON")]
                 (if f
                   (write-js (f x) ind depth out)
                   (write-entries (filter (fn [e] (not (skip? (nth e 1))))
                                          (map (fn [k] [k (j/get-prop x k)]) (j/own-keys x)))
                                  "{" "}" ind depth out)))
    (map? x) (write-entries (map (fn [e] [(let [k (key e)] (cond (keyword? k) (name k) (number? k) (j/to-str k) :else (str k))) (val e)]) x) "{" "}" ind depth out)
    (or (seq? x) (set? x)) (write-entries (map (fn [v] [nil v]) x) "[" "]" ind depth out)
    :else (conj out (json/quote-str (str x)))))

(defn stringify
  ([x] (stringify x nil nil))
  ([x _replacer space]
   (if (skip? x)
     nil
     (let [ind (cond (number? space) (apply str (repeat (min 10 (int space)) " "))
                     (string? space) (subs space 0 (min 10 (count space)))
                     :else "")]
       (apply str (write-js x ind 0 []))))))

(defn- arg [args k] (nth args k nil))

(def json-object
  (j/register-global! "JSON"
    (j/make-box "js.JSON"
      [["parse" (fn [& a] (parse (arg a 0)))]
       ["stringify" (fn [& a] (stringify (arg a 0) (arg a 1) (arg a 2)))]])))
