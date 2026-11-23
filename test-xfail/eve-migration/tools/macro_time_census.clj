;; macro_time_census.clj — EM4 EVM-10b's measurement: what VS's macro evaluator would have to run for eve's type
;; macros to expand on VS (fork a), against what eve's macros keep as macro-time state (fork b).
;;
;; From eve's type macros (the roots below), every definition their expansion reaches is followed through its source
;; on a JVM whose eve.types is VS's (mktree.sh's classpath). For each reached definition: how its value is defined —
;; macro parity (vs/src/vs/analyzer.vs, the macro evaluator's user table) captures a defn's arities, a literal init
;; and an alias, nothing else; for each clojure.core / clojure.string var a reached body names: whether it is in the
;; evaluator's catalog (mx-core-cat, analyzer.vs, read 2026-10-19), a special form it runs (mx-special?), or a macro;
;; and every macro-time state cell (an atom a reached def holds, a swap! / reset! a reached body makes).
;;
;; usage: clojure -Sdeps '{:paths [<the vehicle's JVM roots>]}' -M macro_time_census.clj
(ns macro-time-census
    (:require [clojure.string :as str]
              [clojure.java.io :as io]))

(def roots
     '[eve.deftype-proto.macros/host-deftype eve.deftype-proto.macros/deftype eve.deftype-proto.macros/register-eve-type!
       eve.deftype/eve-deftype eve.deftype/deftype eve.deftype/eve-extend-type eve.deftype/extend-host-vectors])

(def catalog
     "analyzer.vs mx-core-cat, categories 1-6, and mx-core-name's clojure.string/join"
     (set (str/split "list list* vector vec hash-map array-map hash-set set cons conj concat seq first second ffirst fnext nfirst nnext last rest next butlast nth nthrest nthnext count empty? not-empty empty peek pop subvec key val get get-in assoc assoc-in dissoc contains? keys vals find select-keys merge into zipmap reverse take drop take-last drop-last interleave interpose partition partition-all range repeat distinct flatten frequencies sort meta with-meta split-at disj str pr-str prn-str print-str name namespace symbol keyword gensym subs join nil? some? true? false? not boolean symbol? keyword? string? number? integer? int? seq? list? vector? map? set? coll? sequential? associative? fn? ifn? char? boolean? qualified-symbol? simple-symbol? qualified-keyword? simple-keyword? ident? = not= identical? distinct? + - * / inc dec max min quot rem mod abs zero? pos? neg? even? odd? < > <= >= == compare map mapv mapcat map-indexed filter filterv remove keep reduce apply some every? not-any? not-every? take-while drop-while sort-by group-by identity constantly comp partial complement juxt update update-in run! macroexpand-1 macroexpand vary-meta ex-info" #" ")))

(def specials '#{quote if do let let* loop loop* recur fn fn* letfn letfn* throw try for doseq dotimes new catch finally def})

(doseq [r roots] (require (symbol (namespace r))))
(require 'eve.types)

(defn- src-forms
       "the top-level forms of the file defining ns n, each with the name it defines"
       [n]
       (let [base (str/replace (str/replace (name n) "-" "_") "." "/")
             url (some #(io/resource (str base %)) [".cljc" ".clj" ".vs"])]
            (with-open [r (clojure.lang.LineNumberingPushbackReader. (io/reader url))]
                       (binding [*ns* (the-ns n) *read-eval* false]
                                (loop [acc {}]
                                      (let [f (read {:eof ::eof :read-cond :allow :features #{:clj}} r)]
                                           (if (= ::eof f)
                                               acc
                                               (recur (if (and (seq? f) (contains? '#{defn defn- def defonce defmacro} (first f)) (symbol? (second f)))
                                                          (assoc acc (second f) f)
                                                          acc)))))))))

(def forms-of (memoize src-forms))

(defn- symbols
       "the symbols a form evaluates: a (quote …) — what the reader leaves of a syntax-quoted template's symbols, the code
   an expansion emits — is not walked"
       [form]
       (filter symbol? (tree-seq (fn [x] (and (coll? x) (not (and (seq? x) (= 'quote (first x)))))) seq form)))

(defn- kind
       "how a def's value is defined, as macro parity sees it"
       [f]
       (let [[op _ & more] f
             init (last more)]
            (cond
             (contains? '#{defn defn-} op) :fn
             (= 'defmacro op) :macro
             (and (seq? init) (contains? '#{fn fn*} (first init))) :fn
             (symbol? init) :alias
             (and (seq? init) (= 'quote (first init))) :literal
             (or (number? init) (string? init) (keyword? init) (nil? init) (boolean? init)) :literal
             (and (coll? init) (not-any? #(or (seq? %) (symbol? %)) (tree-seq coll? seq init))) :literal
             (and (seq? init) (= 'atom (first init))) :atom
             :else :computed)))

(def core-ns '#{clojure.core clojure.string})

(defn census []
      (loop [queue (vec roots) seen #{} defs {} core {} state []]
            (if (empty? queue)
                {:defs defs :core core :state state}
                (let [q (peek queue) queue (pop queue)]
                     (if (contains? seen q)
                         (recur queue seen defs core state)
                         (let [n (symbol (namespace q)) nm (symbol (name q))
                               f (get (forms-of n) nm)
                               syms (if f (symbols (drop 2 f)) [])
                               resolved (keep (fn [s] (when-let [v (try (ns-resolve (the-ns n) s) (catch Exception _ nil))]
                                                                (when (var? v) [s v])))
                                              syms)
                               eve-deps (for [[_ v] resolved :let [vn (ns-name (.ns ^clojure.lang.Var v))]
                                              :when (not (contains? core-ns vn))]
                                             (symbol (name vn) (name (.sym ^clojure.lang.Var v))))
                               core-uses (for [[_s v] resolved :let [vn (ns-name (.ns ^clojure.lang.Var v))]
                                               :when (contains? core-ns vn)]
                                              [(symbol (name vn) (name (.sym ^clojure.lang.Var v))) (boolean (:macro (meta v)))])
                               st (for [s syms :when (contains? '#{swap! reset! vswap! vreset! atom volatile! deref} s)] [q s])]
                              (recur (into queue eve-deps)
                                     (conj seen q)
                                     (assoc defs q (if f (kind f) :no-source))
                                     (reduce (fn [m [c mac?]] (update m c (fn [x] {:macro? mac? :uses (inc (:uses x 0)) :from (conj (:from x #{}) q)})))
                                             core core-uses)
                                     (into state st))))))))

(let [{:keys [defs core state]} (census)
      by-kind (group-by val defs)
      fns (for [[c {:keys [macro? uses from]}] core :when (not macro?)
                :let [nm (name c)]
                :when (not (or (contains? catalog nm) (contains? specials (symbol nm))))]
               [c uses (count from)])
      macros (for [[c {:keys [macro? uses]}] core :when (and macro? (not (contains? specials (symbol (name c)))))] [c uses])]
     (println "REACHED" (count defs) "definitions:" (into (sorted-map) (map (fn [[k v]] [k (count v)]) by-kind)))
     (doseq [k [:computed :atom :no-source]]
            (println (str "  " (name k) ":") (sort (map key (get by-kind k)))))
     (println "CORE FNS OUTSIDE THE CATALOG" (count fns) "(name, call sites, reaching definitions):")
     (doseq [[c u d] (sort-by (comp str first) fns)] (println "  " c u d))
     (println "CORE MACROS NAMED" (count macros) ":" (sort (map (comp name first) macros)))
     (println "MACRO-TIME STATE (definition, op):" (sort-by str (distinct state))))
(shutdown-agents)
