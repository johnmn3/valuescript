;; vs-test-timeout: 120
;; gaps: TS-U1.8
(ns u1-param-feed-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.7, §3's ledger of 2026-12-18): the
   producers of a `:none` no value has. Written 2026-12-18, not built, not run.
   - A parameter is the caller's. 86 corpus type lines of 97c8a4f76d7 hold a `:none` parameter and their callers a
     `:none` result (vs.analyzer/ty-vset-into read `[:fn [[:none :none] :none]]`): a self call had unified its
     arguments with the parameters, and the cycle rule iterated the parameter from `:none`. Since THE PARAMETER FEED
     (analyzer.vs, above ty-gen-lambda) a fixed arity's parameter is, in the body, the join of the caller's argument
     and what the defn's own calls and its recur outside a loop pass; since THE PARAMETER BAR (above ty-cyc-unmake) no
     component is closed over a variable standing where a caller's value arrives.
   - No prelude row's result is a variable of its own: sixteen rows answer `[:any [:interop \"<leaf>\"]]`, and
     `reduced` its argument. Before, a ground call of one read `:none`.
   - `:none` stays what a throw reads.
   The exact texts below are derived by hand from §2.7's rules and from u1_infer_test's `cl` (a loop whose vector
   starts `[]` and is conj'd reads `[:vec :long]`); none was read from a run."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(def src
  (str "(ns t)\n"
       ;; a counter through a self call
       "(defn cd [n] (if (< n 1) 0 (cd (dec n))))\n"
       "(defn use-cd [] (cd 5))\n"
       ;; an accumulator through a self call, and through a recur outside a loop
       "(defn go [acc n] (if (< n 1) acc (go (conj acc n) (dec n))))\n"
       "(defn use-go [] (go [] 3))\n"
       "(defn rgo [acc n] (if (< n 1) acc (recur (conj acc n) (dec n))))\n"
       "(defn use-rgo [] (rgo [] 3))\n"
       ;; a parameter passed on as it came
       "(defn keep-it [acc n] (if (< n 1) acc (keep-it acc (dec n))))\n"
       "(defn use-keep [] (keep-it [1 2] 3))\n"
       ;; a parameter fed a wider type than the caller's
       "(defn halve [n] (if (< n 1) n (halve (/ n 2))))\n"
       "(defn use-halve [] (halve 8))\n"
       ;; the rows whose result was a variable of its own
       "(defn tr [v] (persistent! (conj! (transient v) 1)))\n"
       "(defn use-tr [] (tr [1 2]))\n"
       "(defn rd [x] (reduced x))\n"
       "(defn use-rd [] (rd 1))\n"
       ;; a throw
       "(defn boom [] (throw (ex-info \"no\" {})))\n"))

(def types (delay (into {} (an/ty-infer-src src))))
(defn- ty [nm] (get @types (str "t/" nm)))
(defn- no-none? [nm] (nil? (re-find #":none" (ty nm))))

(deftest a-recursive-defn-has-no-none-parameter
  (is (no-none? "cd"))
  (is (no-none? "go"))
  (is (no-none? "rgo"))
  (is (no-none? "keep-it"))
  (is (no-none? "halve")))

(deftest a-caller-reads-the-fed-parameter
  (is (= "[:fn [[] :long]]" (ty "use-cd")))
  (is (= "[:fn [[] [:vec :long]]]" (ty "use-go")))             ;; [] joined with the conj's vector, as a loop's binding is
  (is (= "[:fn [[] [:vec :long]]]" (ty "use-rgo")))
  (is (= "[:fn [[] [:tuple :long :long]]]" (ty "use-keep"))))  ;; nothing new is fed: the caller's own type

;; NEGATIVE: the caller's :long is not the answer where the body feeds a quotient back
(deftest a-wider-feed-widens-the-result
  (is (no-none? "use-halve"))
  (is (not= "[:fn [[] :long]]" (ty "use-halve"))))

(deftest a-host-leaf-answers-any-with-its-name
  (is (= "[:fn [[] [:any [:interop \"persistent!\"]]]]" (ty "use-tr")))
  (is (= "[:fn [[] :long]]" (ty "use-rd"))))

;; NEGATIVE: the empty type is still a throw's
(deftest a-throw-is-still-none
  (is (= "[:fn [[] :none]]" (ty "boom"))))

(deftest every-definition-has-a-canonical-summary
  (is (= 15 (count @types)))
  (is (every? (fn [[_ s]] (= s (an/ty-canon s))) @types)))
