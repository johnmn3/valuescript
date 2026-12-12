(ns vs.vsm.export
  "vs.vsm.export — the kernel's checked declarations as a lean4export NDJSON file, format 3.1.0
   (docs/type-system/U6-vsm-model.md §2.7 step 1): the file Lean 4's own kernel replays in `vs recheck`. The format is
   the one replikativ/ansatz's writer and Lean's replay share (ansatz 1611f9a src/ansatz/export/writer.clj, read as
   the reference): one JSON object a line —
     {\"in\":i,\"str\":{\"pre\":p,\"str\":s}}            a name component; the anonymous name is 0
     {\"il\":i,\"succ\":l} · \"max\":[a,b] · \"imax\":[a,b] · \"param\":n   a level; zero is 0
     {\"ie\":i,\"bvar\":k} · \"sort\" · \"const\" · \"app\" · \"lam\" · \"forallE\" · \"letE\" · \"natVal\"   a term
     {\"axiom\":…} {\"def\":…} {\"thm\":…} {\"inductive\":{\"types\":[…],\"ctors\":[…],\"recs\":[…]}}
   each after the names, levels and terms it uses. An inductive block is one record holding its types, its
   constructors and its recursors with their rules: Lean generates its own and requires the file's to equal them.

   The closure of a set of roots is every constant their types, values and rules name, an inductive with its whole
   block, written in the order the kernel accepted them (which is a dependency order).

   It is a serialization, outside the trust base only in this sense: Lean checks what this file says, so a wrong
   file is a refusal there or a different statement, which is why §2.7 reads the file back and compares."
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.vsm.kernel :as k]))

(def format-version "3.1.0")

;; ── the closure ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- block-of
  "the names one record holds for the constant d: an inductive's whole block (types, constructors, recursors), else
   the constant alone"
  [env d]
  (let [head (case (:kind d)
               :induct d
               :ctor (k/decl env (:induct d))
               :rec (k/decl env (:induct d))
               nil)]
    (if (nil? head)
      [(:name d)]
      (let [types (:all head)]
        (vec (concat types
                     (mapcat (fn [t] (:ctors (k/decl env t))) types)
                     (map (fn [t] (str t ".rec")) types)))))))

(defn- decl-terms [d]
  (case (:kind d)
    (:def :theorem) [(:type d) (:value d)]
    :rec (into [(:type d)] (map :rhs (:rules d)))
    [(:type d)]))

(defn- has-nat-lit? [t]
  (case (nth t 0)
    :nat true
    :app (or (has-nat-lit? (nth t 1)) (has-nat-lit? (nth t 2)))
    (:lam :pi) (or (has-nat-lit? (nth t 2)) (has-nat-lit? (nth t 3)))
    :let (or (has-nat-lit? (nth t 2)) (has-nat-lit? (nth t 3)) (has-nat-lit? (nth t 4)))
    false))

(defn closure
  "the names of every constant the roots depend on, the roots included (a set)"
  [env roots]
  (loop [todo (vec roots) seen #{}]
    (if (empty? todo)
      seen
      (let [nm (peek todo) todo (pop todo)]
        (if (contains? seen nm)
          (recur todo seen)
          (let [d (k/decl env nm)]
            (when (nil? d) (throw (ex-info (str "vs.vsm.export: unknown constant " nm) {:name nm})))
            (let [block (block-of env d)
                  terms (mapcat (fn [b] (decl-terms (k/decl env b))) block)
                  used (reduce (fn [acc t] (k/consts-of t acc)) #{} terms)
                  used (if (some has-nat-lit? terms) (conj used "Nat") used)]
              (recur (into todo (remove seen (concat block used))) (into seen block)))))))))

;; ── the tables ───────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- mk-tables [] (atom {:lines [] :names {} :levels {} :exprs {} :n 1 :l 1 :e 0}))

(defn- line! [t s] (swap! t update :lines conj s) nil)

(defn- json-str [s]
  (str "\""
       (apply str (map (fn [c]
                         (let [u (int c)]
                           (cond (= u 34) "\\\""
                                 (= u 92) "\\\\"
                                 (= u 10) "\\n"
                                 (= u 13) "\\r"
                                 (= u 9) "\\t"
                                 (< u 32) (str "\\u00" (subs "0123456789abcdef" (quot u 16) (inc (quot u 16)))
                                               (subs "0123456789abcdef" (rem u 16) (inc (rem u 16))))
                                 :else (str c))))
                       s))
       "\""))

(defn- name-id
  "the id of the dotted name s; each component is written once, after its prefix"
  [t s]
  (if (or (nil? s) (= "" s))
    0
    (or (get (:names @t) s)
        (let [i (str/last-index-of s ".")
              pre (if (some? i) (name-id t (subs s 0 i)) 0)
              last (if (some? i) (subs s (inc i)) s)
              id (:n @t)]
          (swap! t (fn [m] (assoc (assoc-in m [:names s] id) :n (inc id))))
          (line! t (str "{\"in\":" id ",\"str\":{\"pre\":" pre ",\"str\":" (json-str last) "}}"))
          id))))

(defn- level-id [t l]
  (if (= :zero (nth l 0))
    0
    (or (get (:levels @t) l)
        (let [body (case (nth l 0)
                     :succ (str "\"succ\":" (level-id t (nth l 1)))
                     :max (str "\"max\":[" (level-id t (nth l 1)) "," (level-id t (nth l 2)) "]")
                     :imax (str "\"imax\":[" (level-id t (nth l 1)) "," (level-id t (nth l 2)) "]")
                     :param (str "\"param\":" (name-id t (nth l 1))))
              id (:l @t)]
          (swap! t (fn [m] (assoc (assoc-in m [:levels l] id) :l (inc id))))
          (line! t (str "{\"il\":" id "," body "}"))
          id))))

(defn- binder-info [bi]
  (case bi
    :implicit "implicit"
    :strict-implicit "strictImplicit"
    :inst-implicit "instImplicit"
    "default"))

(defn- node!
  "the id of the node with key k (its kind and its children's ids), written when it is new"
  [t k body]
  (or (get (:exprs @t) k)
      (let [id (:e @t)]
        (swap! t (fn [m] (assoc (assoc-in m [:exprs k] id) :e (inc id))))
        (line! t (str "{\"ie\":" id "," body "}"))
        id)))

(defn- expr-id
  "the id of the term x, its subterms written first; equal subterms share one id"
  [t x]
  (case (nth x 0)
    :bvar (node! t [0 (nth x 1)] (str "\"bvar\":" (nth x 1)))
    :sort (let [l (level-id t (nth x 1))] (node! t [1 l] (str "\"sort\":" l)))
    :const (let [n (name-id t (nth x 1))
                 us (mapv (fn [l] (level-id t l)) (nth x 2))]
             (node! t [2 n us] (str "\"const\":{\"name\":" n ",\"us\":[" (str/join "," us) "]}")))
    :app (let [f (expr-id t (nth x 1)) a (expr-id t (nth x 2))]
           (node! t [3 f a] (str "\"app\":{\"fn\":" f ",\"arg\":" a "}")))
    (:lam :pi) (let [lam? (= :lam (nth x 0))
                     n (name-id t (nth x 1))
                     ty (expr-id t (nth x 2))
                     b (expr-id t (nth x 3))
                     bi (binder-info (k/bi-of x))]
                 (node! t [(if lam? 4 5) n ty b bi]
                        (str (if lam? "\"lam\":{" "\"forallE\":{") "\"name\":" n ",\"type\":" ty ",\"body\":" b
                             ",\"binderInfo\":\"" bi "\"}")))
    :let (let [n (name-id t (nth x 1))
               ty (expr-id t (nth x 2))
               v (expr-id t (nth x 3))
               b (expr-id t (nth x 4))]
           (node! t [6 n ty v b]
                  (str "\"letE\":{\"name\":" n ",\"type\":" ty ",\"value\":" v ",\"body\":" b ",\"nondep\":false}")))
    :nat (let [s (str/replace (str (nth x 1)) "N" "")] (node! t [7 s] (str "\"natVal\":\"" s "\"")))
    (throw (ex-info (str "vs.vsm.export: not a closed term: " (pr-str (nth x 0))) {}))))

(defn- ids [xs] (str "[" (str/join "," xs) "]"))

(defn- lparams [t d] (ids (map (fn [u] (name-id t u)) (:levels d))))

;; ── the declarations ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- write-single! [t d]
  (let [ty (expr-id t (:type d))
        n (name-id t (:name d))
        lps (lparams t d)]
    (case (:kind d)
      :axiom (line! t (str "{\"axiom\":{\"name\":" n ",\"levelParams\":" lps ",\"type\":" ty ",\"isUnsafe\":false}}"))
      :def (let [v (expr-id t (:value d))]
             (line! t (str "{\"def\":{\"name\":" n ",\"levelParams\":" lps ",\"type\":" ty ",\"value\":" v
                           ",\"hints\":{\"regular\":" (:height d) "},\"safety\":\"safe\",\"all\":[" n "]}}")))
      :theorem (let [v (expr-id t (:value d))]
                 (line! t (str "{\"thm\":{\"name\":" n ",\"levelParams\":" lps ",\"type\":" ty ",\"value\":" v
                               ",\"all\":[" n "]}}"))))))

(defn- write-inductive! [t env head]
  (let [types (mapv (fn [nm] (k/decl env nm)) (:all head))
        ctors (vec (mapcat (fn [d] (map (fn [c] (k/decl env c)) (:ctors d))) types))
        recs (mapv (fn [d] (k/decl env (str (:name d) ".rec"))) types)
        all (ids (map (fn [d] (name-id t (:name d))) types))
        type-json (fn [d]
                    (let [ty (expr-id t (:type d))]
                      (str "{\"name\":" (name-id t (:name d)) ",\"levelParams\":" (lparams t d) ",\"type\":" ty
                           ",\"numParams\":" (:params d) ",\"numIndices\":" (:indices d) ",\"all\":" all
                           ",\"ctors\":" (ids (map (fn [c] (name-id t c)) (:ctors d)))
                           ",\"numNested\":0,\"isRec\":" (boolean (:rec? d)) ",\"isUnsafe\":false,\"isReflexive\":"
                           (boolean (:reflexive? d)) "}")))
        ctor-json (fn [d]
                    (let [ty (expr-id t (:type d))]
                      (str "{\"name\":" (name-id t (:name d)) ",\"levelParams\":" (lparams t d) ",\"type\":" ty
                           ",\"induct\":" (name-id t (:induct d)) ",\"cidx\":" (:cidx d) ",\"numParams\":" (:params d)
                           ",\"numFields\":" (:fields d) ",\"isUnsafe\":false}")))
        rule-json (fn [r]
                    (let [rhs (expr-id t (:rhs r))]
                      (str "{\"ctor\":" (name-id t (:ctor r)) ",\"nfields\":" (:fields r) ",\"rhs\":" rhs "}")))
        rec-json (fn [d]
                   (let [ty (expr-id t (:type d))
                         rules (mapv rule-json (:rules d))]
                     (str "{\"name\":" (name-id t (:name d)) ",\"levelParams\":" (lparams t d) ",\"type\":" ty
                          ",\"all\":" all ",\"numParams\":" (:params d) ",\"numIndices\":" (:indices d)
                          ",\"numMotives\":" (:motives d) ",\"numMinors\":" (:minors d)
                          ",\"rules\":[" (str/join "," rules) "],\"k\":" (boolean (:k d)) ",\"isUnsafe\":false}")))
        ;; the members first: they write the names and terms they use
        ts (mapv type-json types)
        cs (mapv ctor-json ctors)
        rs (mapv rec-json recs)]
    (line! t (str "{\"inductive\":{\"types\":[" (str/join "," ts) "],\"ctors\":[" (str/join "," cs) "],\"recs\":["
                  (str/join "," rs) "]}}"))))

(defn- meta-line []
  (str "{\"meta\":{\"exporter\":{\"name\":\"vs.vsm.export\",\"version\":\"" format-version "\"},"
       "\"lean\":{\"githash\":\"\",\"version\":\"4.33.1\"},\"format\":{\"version\":\"" format-version "\"}}}"))

(defn ndjson
  "the export of the closure of `roots` in env: {:text the file's text :declarations how many constants it holds
   (types, constructors and recursors each count) :axioms the set of axiom names among them :names :levels :exprs}"
  [env roots]
  (let [need (closure env roots)
        t (mk-tables)]
    (line! t (meta-line))
    (let [r (reduce
             (fn [acc nm]
               (if-not (contains? need nm)
                 acc
                 (let [d (k/decl env nm)]
                   (case (:kind d)
                     :induct (do (when (= nm (first (:all d))) (write-inductive! t env d))
                                 (update acc :n inc))
                     (:ctor :rec) (update acc :n inc)
                     :axiom (do (write-single! t d) (update (update acc :n inc) :axioms conj nm))
                     (do (write-single! t d) (update acc :n inc))))))
             {:n 0 :axioms #{}}
             (k/decl-names env))
          m @t]
      {:text (str (str/join "\n" (:lines m)) "\n")
       :declarations (:n r)
       :axioms (:axioms r)
       :names (dec (:n m))
       :levels (dec (:l m))
       :exprs (:e m)})))

(defn write-ndjson!
  "writes the export of the closure of `roots` to `path`: {:declarations n :axioms #{…} :names :levels :exprs}"
  [env roots path]
  (let [r (ndjson env roots)]
    (when-not (fs/write-file path (:text r))
      (throw (ex-info (str "vs.vsm.export: cannot write " path) {:path path})))
    (dissoc r :text)))
