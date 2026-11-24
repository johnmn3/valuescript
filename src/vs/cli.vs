;; cli.vs — command-line option parsing (ns vs.cli): clojure.tools.cli's public contract, written in ValueScript.
;;
;;   (parse-opts args option-specs & {:in-order :no-defaults :strict :summary-fn})
;;     → {:options {id value} :arguments [string] :summary string :errors [string] | nil}
;;   (summarize compiled-specs)          the summary :summary holds by default
;;   (format-lines lens parts)           rows of columns, each two spaces then left-justified to its width
;;   (make-summary-part show-defaults? compiled-spec)   one row: [opt default desc] or [opt desc]
;;   (get-default-options option-specs)  the :default map, then each :default-fn's result applied as tools.cli does
;;
;; The contract is tools.cli 1.2.245's (the release cohost's dev/cli-demo resolves; org.clojure/tools.cli on Maven
;; Central, clojure/tools/cli.cljc), observable behaviour for observable behaviour: the GNU conventions (`-abc`
;; clusters, `-p80` and `-p 80`, `--port=80` and `--port 80`, `--` ending the options), `--[no-]flag` long options,
;; the option-spec vector and map formats and every spec key, the error strings, the summary's columns, and the
;; AssertionErrors a malformed spec list raises, each naming the condition it failed as tools.cli's :post prints it.
;; docs/chicory-selfhost/BUILD-CUTOVER.md §3 places this namespace in the `vs` command's load chain: below vs.main and
;; below cohost, so the CLI's front depends on neither cohost nor a Maven fetch.
;;
;; Not carried: the deprecated legacy `cli` fn (tools.cli's "Legacy API", superseded by parse-opts since 0.4.x), and
;; the unreleased `:subcommand` option of tools.cli's master branch.
;;
;; A user namespace (no {:vs/lang true}): Clojure's model — `count`, `subs` and the summary's widths read characters,
;; `str` of 1.0 is "1.0" — which is the model tools.cli's own behaviour is defined in.

(ns vs.cli
  "Command-line option parsing: clojure.tools.cli 1.2.245's public contract (parse-opts, summarize, format-lines,
   make-summary-part, get-default-options), written in ValueScript."
  (:require [clojure.string :as str]))

;; ── the arguments, as tokens ─────────────────────────────────────────────────────────────────────────────────────────
;; A token is [:short-opt "-p"] / [:long-opt "--port"], with a third element when an argument was taken for it:
;; [:short-opt "-p" "80"]. `required` is the set of option strings that take an argument.

(defn- cluster-tokens
  "The tokens of the short-option cluster `arg` (\"-abc\") and the arguments after it that are left. Each character is
   an option of its own until one that takes an argument: that one takes the rest of the cluster (\"-p80\"), or, when
   the cluster ends with it, the next argument (\"-p 80\", nil when there is none)."
  [required arg more]
  (loop [tokens [] cs (rest arg)]
    (let [o (str \- (first cs))
          tail (next cs)]
      (cond
        (not (contains? required o)) (if tail
                                       (recur (conj tokens [:short-opt o]) tail)
                                       [(conj tokens [:short-opt o]) more])
        tail [(conj tokens [:short-opt o (str/join tail)]) more]
        :else [(conj tokens [:short-opt o (first more)]) (rest more)]))))

(defn- tokenize-args
  "[tokens arguments]: `args` read as options and their arguments, and the arguments that are neither. `--` ends the
   options: every argument after it is an argument. `--long=value` always takes the value, even an empty one, whether
   the option takes an argument or not; `--long` takes the next argument when it is in `required`. With `in-order`,
   the first argument that is not an option or an option's argument ends the options."
  [required args in-order]
  (loop [tokens [] argv [] args args]
    (let [[arg & more] args]
      (cond
        (not arg) [tokens argv]
        (re-find #"^--$" arg) (recur tokens (into argv more) [])
        (re-find #"^--\S+=" arg) (recur (conj tokens (into [:long-opt] (str/split arg #"=" 2))) argv more)
        (re-find #"^--" arg) (if (contains? required arg)
                               (let [optarg (first more)]
                                 (recur (conj tokens (if optarg [:long-opt arg optarg] [:long-opt arg]))
                                        argv (rest more)))
                               (recur (conj tokens [:long-opt arg]) argv more))
        (re-find #"^-." arg) (let [[ts more] (cluster-tokens required arg more)]
                               (recur (into tokens ts) argv more))
        in-order [tokens (into argv args)]
        :else (recur tokens (conj argv arg) more)))))

;; ── option specs ─────────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private spec-keys
  [:id :short-opt :long-opt :required :desc
   :default :default-desc :default-fn
   :parse-fn :assoc-fn :update-fn :multi :post-validation
   :validate-fn :validate-msg :missing])

(defn- select-spec-keys
  "The spec keys of map `m`. While *assert* is true, a key that is not one is named on *err*, as tools.cli warns."
  [m]
  (when *assert*
    (let [unknown (keys (apply dissoc m spec-keys))]
      (when (seq unknown)
        (binding [*out* *err*]
          (println (str "Warning: The following options to parse-opts are unrecognized: "
                        (str/join ", " unknown)))))))
  (select-keys m spec-keys))

(defn- compile-spec
  "A spec vector [short-opt long-opt desc & {:as props}] as a spec map. The leading strings (or nils) are positional;
   the long option's own spelling may carry its argument's name, \"--port PORT\" or \"--port=PORT\", which becomes
   :required; its name without the dashes (and without a \"[no-]\") becomes :id. `:validate [fn msg …]` becomes
   :validate-fn and :validate-msg. Every key given in props wins over what the positions say."
  [spec]
  (let [positional (take-while (fn [x] (or (string? x) (nil? x))) spec)
        props (apply hash-map (drop (count positional) spec))
        [short-opt long-opt desc] positional
        long-opt (or long-opt (:long-opt props))
        [long-opt required] (when long-opt
                              (rest (re-find #"^(--[^ =]+)(?:[ =](.*))?" long-opt)))
        id (when long-opt
             (keyword (nth (re-find #"^--(\[no-\])?(.*)" long-opt) 2)))
        validate (:validate props)
        [validate-fn validate-msg] (when (seq validate)
                                     (apply map vector (partition 2 2 (repeat nil) validate)))]
    (merge {:id id
            :short-opt short-opt
            :long-opt long-opt
            :required required
            :desc desc
            :validate-fn validate-fn
            :validate-msg validate-msg}
           (select-spec-keys (dissoc props :validate)))))

(defn- distinct?*
  "Whether no two items of `coll` are equal — tools.cli's (apply distinct? coll), true for an empty one. Counted
   against the set of its items rather than spread through `apply`: on the shipped pair (apply distinct? xs) throws
   ArityException past three items."
  [coll]
  (= (count coll) (count (set coll))))

(defn- as-vector
  "The value at `k` as a vector of one, when it is there and is neither nil nor a collection."
  [m k]
  (if (contains? m k)
    (update m k (fn [v] (cond (nil? v) nil
                              (coll? v) v
                              :else [v])))
    m))

(defn- one-way-to-store?
  "tools.cli's sixth condition on compiled specs: none has both :assoc-fn and :update-fn. Its :post spells it
   (every? (comp not (partial every? identity)) …), and `not` as a value trips on the shipped pair (RUN-TRIP … not), so
   the condition is written with `not` called and raises the AssertionError itself, naming the condition as
   tools.cli's :post prints it; true when it holds."
  [specs]
  (assert* (every? (fn [fns] (not (every? identity fns))) (map (juxt :assoc-fn :update-fn) specs))
           "(every? (comp not (partial every? identity)) (map (juxt :assoc-fn :update-fn) %))")
  true)

(defn- compile-option-specs
  "The option specs, vectors or maps, as spec maps (a map's spec keys are taken as they are). The conditions below
   are tools.cli's, checked in its order: a spec without an :id, two specs with the same :id that both have a truthy
   :default (or :default-fn), two with the same short or long option, or one with both :assoc-fn and :update-fn, is an
   AssertionError naming the first condition that failed."
  [option-specs]
  {:post [(every? :id %)
          (distinct?* (map :id (filter :default %)))
          (distinct?* (map :id (filter :default-fn %)))
          (distinct?* (remove nil? (map :short-opt %)))
          (distinct?* (remove nil? (map :long-opt %)))
          (one-way-to-store? %)]}
  (map (fn [spec]
         (-> (if (map? spec) (select-spec-keys spec) (compile-spec spec))
             (as-vector :validate-fn)
             (as-vector :validate-msg)))
       option-specs))

(defn- default-option-map
  "{id value} of every spec that has `default-key` (:default or :default-fn); a later spec with the same id wins."
  [specs default-key]
  (reduce (fn [m s] (if (contains? s default-key) (assoc m (:id s) (get s default-key)) m))
          {} specs))

(defn- missing-errors
  "{id message} of every spec with a :missing message."
  [specs]
  (reduce (fn [m s] (if (:missing s) (assoc m (:id s) (:missing s)) m))
          {} specs))

(defn- find-spec
  "The first spec whose `opt-type` option (:short-opt or :long-opt) is `opt`. A \"--[no-]x\" long option is both
   \"--x\" and \"--no-x\"."
  [specs opt-type opt]
  (some (fn [spec]
          (when-let [spec-opt (get spec opt-type)]
            (let [flag-tail (second (re-find #"^--\[no-\](.*)" spec-opt))
                  candidates (if flag-tail
                               #{(str "--" flag-tail) (str "--no-" flag-tail)}
                               #{spec-opt})]
              (when (contains? candidates opt) spec))))
        specs))

;; ── values and their errors ──────────────────────────────────────────────────────────────────────────────────────────

(defn- pr-join [& xs]
  (pr-str (str/join \space xs)))

(defn- missing-required-error [opt example-required]
  (str "Missing required argument for " (pr-join opt example-required)))

(defn- parse-error [opt optarg msg]
  (str "Error while parsing option " (pr-join opt optarg) ": " msg))

(defn- validation-error [value opt optarg msg]
  (str "Failed to validate " (pr-join opt optarg)
       (if msg (str ": " (if (string? msg) msg (msg value))) "")))

(defn- validate
  "[value nil] when every :validate-fn holds for `value`, in order; else [::error message] for the first that returns
   falsey or throws, its message the :validate-msg at its place (a string, or a fn of the value)."
  [value spec opt optarg]
  (let [{:keys [validate-fn validate-msg]} spec]
    (or (loop [[vfn & vfns] validate-fn
               [msg & msgs] validate-msg]
          (when vfn
            (if (try (vfn value) (catch Throwable _ nil))
              (recur vfns msgs)
              [::error (validation-error value opt optarg msg)])))
        [value nil])))

(defn- parse-value
  "[value nil] or [::error message]: the :parse-fn's result (an exception it throws is the error, its str the
   message), then validated unless the spec validates after its value is stored (:post-validation)."
  [value spec opt optarg]
  (let [parse-fn (:parse-fn spec)
        [value error] (if parse-fn
                        (try
                          [(parse-fn value) nil]
                          (catch Throwable e
                            [nil (parse-error opt optarg (str e))]))
                        [value nil])]
    (cond error [::error error]
          (:post-validation spec) [value nil]
          :else (validate value spec opt optarg))))

(defn- neg-flag?
  "Whether `opt` is the \"--no-\" spelling of a \"--[no-]\" spec."
  [spec opt]
  (and (:long-opt spec)
       (re-find #"^--\[no-\]" (:long-opt spec))
       (re-find #"^--no-" opt)))

(defn- parse-optarg
  "An option's value: its argument when the spec takes one (an error when it is missing), else true — false for the
   \"--no-\" spelling — then through parse-value."
  [spec opt optarg]
  (let [required (:required spec)]
    (if (and required (nil? optarg))
      [::error (missing-required-error opt required)]
      (parse-value (if required optarg (not (neg-flag? spec opt))) spec opt optarg))))

(defn- take-token
  "One token folded into [options ids errors]: an unknown option, a value that failed, or (strict) an argument that is
   itself an option is an error; else the value is stored — :update-fn, :assoc-fn, else assoc — and its id noted."
  [specs strict [m ids errors] [opt-type opt optarg]]
  (if-let [spec (find-spec specs opt-type opt)]
    (let [[value error] (parse-optarg spec opt optarg)
          id (:id spec)]
      (cond
        (= value ::error) [m ids (conj errors error)]
        (and strict (or (find-spec specs :short-opt optarg)
                        (find-spec specs :long-opt optarg)))
        [m ids (conj errors (missing-required-error opt (:required spec)))]
        :else
        (let [m' (if-let [update-fn (:update-fn spec)]
                   (if (:multi spec)
                     (update m id update-fn value)
                     (update m id update-fn))
                   ((get spec :assoc-fn assoc) m id value))]
          (if (:post-validation spec)
            (let [[value error] (validate (get m' id) spec opt optarg)]
              (if (= value ::error)
                [m ids (conj errors error)]
                [m' (conj ids id) errors]))
            [m' (conj ids id) errors]))))
    [m ids (conj errors (str "Unknown option: " (pr-str opt)))]))

(defn- parse-option-tokens
  "[options errors]: the tokens folded over the :default values, then a :missing message for each spec whose id has
   no value, then each :default-fn — given the options as the tokens left them — for each id no token set. With
   `no-defaults`, only the ids a token set are kept."
  [specs tokens no-defaults strict]
  (let [[m ids errors] (reduce (fn [acc token] (take-token specs strict acc token))
                               [(default-option-map specs :default) [] []]
                               tokens)
        errors (reduce (fn [errors [id error]] (if (contains? m id) errors (conj errors error)))
                       errors (missing-errors specs))
        given (set ids)
        m' (reduce (fn [m' [id f]] (if (contains? given id) m' (assoc m' id (f m))))
                   m (default-option-map specs :default-fn))]
    [(if no-defaults (select-keys m' ids) m') errors]))

;; ── the summary ──────────────────────────────────────────────────────────────────────────────────────────────────────

(defn make-summary-part
  "Given a single compiled option spec, turn it into a formatted string,
  optionally with its default values if requested."
  [show-defaults? spec]
  (let [{:keys [short-opt long-opt required desc default default-desc default-fn]} spec
        opt (cond (and short-opt long-opt) (str short-opt ", " long-opt)
                  long-opt (str "    " long-opt)
                  short-opt short-opt)
        opt (if required (str opt \space required) opt)
        dd (or default-desc
               (when (contains? spec :default)
                 (if (some? default) (str default) "nil"))
               (when default-fn "<computed>")
               "")]
    (if show-defaults?
      [opt dd (or desc "")]
      [opt (or desc "")])))

(defn- column-format
  "The format of one column `n` wide: two spaces, then the value left-justified to the width — `%s` at width 0, which
   a `%-0s` would refuse."
  [n]
  (str "  %" (when-not (zero? n) (str "-" n)) "s"))

(defn- format-row
  "One row: each column formatted to its width, the trailing blanks trimmed — tools.cli's (apply format <the row's
   format> part), one column at a time. A value past the widths is ignored, as format ignores an extra argument; a
   width with no value is format's own MissingFormatArgumentException. (On the shipped pair, (apply format fmt xs)
   throws ArityException past three arguments, and a three-column summary needs four.)"
  [lens part]
  (let [n (count part)]
    (str/trimr (str/join (map-indexed (fn [i w]
                                        (if (< i n)
                                          (format (column-format w) (nth part i))
                                          (format (column-format w))))
                                      lens)))))

(defn format-lines
  "Format a sequence of summary parts into columns. lens is a sequence of
  lengths to use for parts. There are two sequences of lengths if we are
  not displaying defaults. There are three sequences of lengths if we
  are showing defaults."
  [lens parts]
  (map (fn [part] (format-row lens part)) parts))

(defn summarize
  "Reduce options specs into a options summary for printing at a terminal.
  Note that the specs argument should be the compiled version. That effectively
  means that you shouldn't call summarize directly. When you call parse-opts
  you get back a :summary key which is the result of calling summarize (or
  your user-supplied :summary-fn option) on the compiled option specs."
  [specs]
  (if (seq specs)
    (let [show-defaults? (some (fn [s] (or (contains? s :default) (contains? s :default-fn))) specs)
          parts (map (fn [s] (make-summary-part show-defaults? s)) specs)
          lens (apply map (fn [& cols] (apply max (map count cols))) parts)]
      (str/join \newline (format-lines lens parts)))
    ""))

;; ── the entry points ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn get-default-options
  "Extract the map of default options from a sequence of option vectors.

  As of 0.4.1, this also applies any :default-fn present.

  tools.cli 1.2.245's own semantics, kept: an id with a :default keeps it, and for any other id the :default-fn is
  called with the :default map and ITS RESULT is applied, as a fn, to the id's value (nil) — so a :default-fn here
  answers a fn of the old value, and one that answers a non-fn throws, exactly as tools.cli does."
  [option-specs]
  (let [specs (compile-option-specs option-specs)
        vals (default-option-map specs :default)]
    (reduce (fn [m [id f]] (if (contains? m id) m (update-in m [id] (f vals))))
            vals
            (default-option-map specs :default-fn))))

(defn- required-arguments
  "The short and long option strings of every spec that takes an argument."
  [specs]
  (reduce (fn [s {:keys [required short-opt long-opt]}]
            (if required (into s (remove nil? [short-opt long-opt])) s))
          #{} specs))

(defn parse-opts
  "Parse arguments sequence according to given option specifications and the
  GNU Program Argument Syntax Conventions:

    https://www.gnu.org/software/libc/manual/html_node/Argument-Syntax.html

  Option specifications are a sequence of vectors with the following format:

    [short-opt long-opt-with-required-description description
     :property value]

  The first three string parameters in an option spec are positional and
  optional, and may be nil in order to specify a later parameter. A spec may
  also be a map of the spec keys, taken as it is.

  The properties: :id :short-opt :long-opt :required :missing :desc :default
  :default-desc :default-fn :parse-fn :assoc-fn :update-fn :multi :validate
  :validate-fn :validate-msg :post-validation — clojure.tools.cli's, with its
  meanings (its parse-opts docstring is the reference).

  parse-opts returns a map with four entries:

    {:options     The options map, keyed by :id, mapped to the parsed value
     :arguments   A vector of unprocessed arguments
     :summary     A string containing a minimal options summary
     :errors      A possible vector of error message strings generated during
                  parsing; nil when no errors exist}

  Options to parse-opts itself: :in-order (stop option processing at the first
  unknown argument), :no-defaults (only the options the arguments set),
  :strict (a required argument that is itself an option is missing), and
  :summary-fn (a fn of the compiled specs that returns the :summary)."
  [args option-specs & options]
  (let [{:keys [in-order no-defaults strict summary-fn]} (apply hash-map options)
        specs (compile-option-specs option-specs)
        [tokens arguments] (tokenize-args (required-arguments specs) args in-order)
        [opts errors] (parse-option-tokens specs tokens no-defaults strict)]
    {:options opts
     :arguments arguments
     :summary ((or summary-fn summarize) specs)
     :errors (when (seq errors) errors)}))
