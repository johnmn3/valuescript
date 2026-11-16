(ns cohost.teavm-sister
  "The TeaVM sister's invoke-member service (Phase 3, SIS-1/SIS-2).

   One var — invoke-member — targeted by the cross-body hot leg as
   {:var 'cohost.teavm-sister/invoke-member :args [<descriptor>]}.
   A descriptor is a plain Eve-representable map:

     {:op      :invoke | :construct | :static |
               :field-get | :field-set | :release | :census
      :class   \"<fqcn>\"          ; construct/static/field-on-class
      :member  \"<name>\"          ; invoke/static/field ops
      :receiver {:cohost/handle \"teavm-<n>-<r>\"} | \"teavm-<n>-<r>\"
      :args    [<Eve value or {:cohost/handle …}> …]
      :static  true}               ; field ops on the class itself

   The result is the plain Eve value when the callee's result is
   data (cohost.atom/representable? — scalars and collections of
   them), or {:cohost/handle \"teavm-<n>-<r>\" :class \"<fqcn>\"}
   when it is a live object. Live objects never cross the value
   plane; handles do (S3 §3.5).

   THE INVOKE SET (the service's census gate): a class is in the
   sister's invoke set iff its package is one of the tier-1 named
   packages below (Lane G's R1 named-package widening — the set
   the fork's reflection supplier answers, checked at build time
   by REFLECT-CENSUS equality) or it is one of the clojure.lang
   data classes (the supplier's CLJ_DATA clause). A descriptor
   naming a class outside the set is refused BY NAME at this
   boundary — an ex-info whose message leads with
   cohost.teavm-sister/out-of-set and names the class, its
   package, and the set — never a silent miss and never an
   approximation. The set is defined ONCE, here; the supplier's
   NAMED_PACKAGES is the same list by the landing's construction,
   and the build's REFLECT-CENSUS is the equality check.

   Invocation resolves members with the service's own NAME-BASED
   matcher over the reflection metadata (getMethods /
   getConstructors / getField) and invokes the chosen
   Method/Constructor/Field object — no runtime class definition,
   no fn* eval, and (after the in-body falsifier measured
   clojure.lang.Reflector unsound in-image at this pin: its
   congruence matcher traps on the C3 §15 zeroed ClassInfo slot,
   and its static path misresolves) no Reflector. Matcher
   semantics are deliberately narrower than Reflector's: exact
   type-name and box-equivalence fits, plus java.lang.Object;
   subtype congruence beyond that refuses BY NAME as
   no-applicable-method rather than approximating. Member-thrown
   exceptions propagate unwrapped, so bodies' error channel
   carries the real class string; the service raises ex-infos of
   its own only for its boundary verdicts: out-of-set,
   stale/unknown handle, unconvertible-argument,
   no-applicable-method, ambiguous-method, bad-descriptor.

   HANDLES (SIS-2): a body-local atom maps handle -> {:object
   live :class fqcn}. A handle ends ONLY by an explicit :release
   descriptor or by this body's death — there is no liveness
   scan, no cross-body arena, no header counter, no journal
   (memory law); a leaked handle is a leaked object in this
   body's heap until release or body death, the ordinary JVM
   failure shape. A descriptor naming a dead handle is the
   stale-handle ex-info, loudly. Callbacks into the caller as
   arguments are refused by the same unconvertible-argument
   verdict (an IFn argument is not Eve-representable, so bodies
   refuses it before it reaches this service; a map claiming to
   be one is refused here)."
  (:require [cohost.atom :as atom-layer])
  (:import [clojure.lang RT]
           [java.lang.reflect Method Constructor Modifier
            InvocationTargetException]))

;; ------------------------------------------------------------------
;; The invoke set — Lane G tier 1, defined once.
;; ------------------------------------------------------------------

(def invoke-set-packages
  "Tier-1 named packages (exact package match; $-inner classes
   ride their outer class's package). Must match
   OpenReflectionSupplier.NAMED_PACKAGES (REFLECT-CENSUS). java.time*
   dropped (unused in-image on the mini / U preflights / cohost
   clojure sources); java.util.zip kept for eve.journal-file CRC32
   and route2.body's reflective CRC32 probes."
  #{"java.lang" "java.lang.reflect" "java.lang.invoke"
    "java.lang.ref" "java.lang.annotation"
    "java.util" "java.util.concurrent" "java.util.concurrent.atomic"
    "java.util.concurrent.locks" "java.util.function" "java.util.zip"
    "java.io" "java.math"})

(def invoke-set-classes
  "The supplier's CLJ_DATA clause: the clojure.lang data classes
   the falsifier's acceptance arms live in. A class list, not a
   package — clojure.lang wholesale is not in the set."
  #{"clojure.lang.PersistentVector" "clojure.lang.PersistentArrayMap"
    "clojure.lang.PersistentHashMap" "clojure.lang.PersistentList"
    "clojure.lang.PersistentQueue" "clojure.lang.PersistentTreeMap"
    "clojure.lang.PersistentHashSet" "clojure.lang.LazySeq"
    "clojure.lang.ASeq" "clojure.lang.Cons" "clojure.lang.Keyword"
    "clojure.lang.Symbol" "clojure.lang.Var" "clojure.lang.Namespace"
    "clojure.lang.Atom" "clojure.lang.Ref" "clojure.lang.Agent"
    "clojure.lang.Numbers" "clojure.lang.Ratio" "clojure.lang.BigInt"
    "clojure.lang.StringSeq" "clojure.lang.ArraySeq"
    "clojure.lang.ChunkedCons" "clojure.lang.Counted"
    "clojure.lang.ExceptionInfo" "clojure.lang.MapEntry"
    "clojure.lang.PersistentVector$Node" "clojure.lang.Tuple"})

(defn- outer-class
  "The outermost class name: $-inner classes ride their outer
   class (the census's own rule)."
  ^String [^String fqcn]
  (let [i (.indexOf fqcn "$")]
    (if (neg? i) fqcn (subs fqcn 0 i))))

(defn- package-of
  ^String [^String fqcn]
  (let [o (outer-class fqcn)
        i (.lastIndexOf o ".")]
    (if (neg? i) "" (subs o 0 i))))

(defn in-invoke-set?
  "True iff fqcn is inside the sister's invoke set (named
   packages by outer-class package, or a CLJ_DATA class by its
   full or outer name)."
  [^String fqcn]
  (boolean
   (or (contains? invoke-set-classes fqcn)
       (contains? invoke-set-classes (outer-class fqcn))
       (contains? invoke-set-packages (package-of fqcn)))))

(defn- gate!
  "Refuse a class outside the invoke set, by name."
  [^String fqcn]
  (when-not (in-invoke-set? fqcn)
    (throw (ex-info (str "cohost.teavm-sister/out-of-set: " fqcn
                         " — package " (package-of fqcn)
                         " is outside the sister invoke set"
                         " (tier-1 named packages + clojure.lang"
                         " data classes); refused by name, not"
                         " approximated")
                    {:cohost.teavm-sister/refusal :out-of-set
                     :class fqcn :package (package-of fqcn)})))
  fqcn)

;; ------------------------------------------------------------------
;; Handles (SIS-2) — body-local atom, explicit release or death.
;; ------------------------------------------------------------------

(defonce ^:private handles (atom {}))
(defonce ^:private handle-counter (atom 0))

(defn- mint-handle!
  [obj ^String fqcn]
  (let [h (str "teavm-" (swap! handle-counter inc) "-" (rand-int 1000000000))]
    (swap! handles assoc h {:object obj :class fqcn})
    h))

(defn- lookup-handle
  [h]
  (or (get @handles h)
      (throw (ex-info (str "cohost.teavm-sister/stale-handle: " h
                           " — no live object under this handle in"
                           " this body (released, or the body that"
                           " minted it has died)")
                      {:cohost.teavm-sister/refusal :stale-handle
                       :handle h}))))

(defn handle-count
  "Live handles in this body — a probe surface for measurements,
   not a liveness mechanism."
  []
  (count @handles))

;; ------------------------------------------------------------------
;; Argument + result mapping across the value plane.
;; ------------------------------------------------------------------

(defn- unwrap-arg
  "A {:cohost/handle …} map becomes the live object; a
   {:vs-type …} shim-instance map is representable data that is
   not the object — refused loudly (S3 §3.5, second edge);
   anything else is already an Eve value and rides as itself."
  [a]
  (cond (and (map? a) (contains? a :cohost/handle))
        (:object (lookup-handle (:cohost/handle a)))

        (and (map? a) (contains? a :vs-type))
        (throw (ex-info (str "cohost.teavm-sister/unconvertible-argument: "
                             "a {:vs-type " (pr-str (:vs-type a)) "} shim"
                             " instance is data, not the live object"
                             " the callee expects; v1 re-materializes"
                             " no class — refused, not approximated")
                        {:cohost.teavm-sister/refusal :unconvertible-argument
                         :vs-type (:vs-type a)}))

        :else a))

(defn- present
  "Data crosses as itself; a live object crosses as a handle."
  [v]
  (if (atom-layer/representable? v)
    v
    {:cohost/handle (mint-handle! v (.getName (class v)))
     :class (.getName (class v))}))

(defn- receiver-entry
  "The descriptor's receiver as its handle entry {:object :class}:
   a handle map or a bare handle string. Every receiver-side op
   gates on the entry's recorded class — the handle boundary is
   the invoke-set boundary."
  [d]
  (let [r (:receiver d)]
    (cond (map? r) (lookup-handle (:cohost/handle r))
          (string? r) (lookup-handle r)
          :else (throw (ex-info (str "cohost.teavm-sister/bad-descriptor: "
                                     ":invoke needs a :receiver handle")
                                {:cohost.teavm-sister/refusal :bad-descriptor
                                 :descriptor d})))))

(defn- receiver-object
  "The descriptor's receiver as a live object."
  [d]
  (:object (receiver-entry d)))

(defn- args-array [d]
  (object-array (mapv unwrap-arg (or (:args d) []))))

;; ------------------------------------------------------------------
;; Member resolution — the service's own NAME-BASED matcher.
;;
;; Why not clojure.lang.Reflector (the route the JVM miniature
;; first proved)? The in-body falsifier (narrow arm, 2026-11-13)
;; measured Reflector unsound in-image at this pin: its static
;; path answered "No matching method invokeStaticMethod found
;; taking 3 args" for a direct-compiled call site, and its
;; congruence matcher (paramArgTypeMatch -> Class.isAssignableFrom)
;; walked a parameter type into the C3 §15 zeroed-ClassInfo slot
;; and TRAPPED the whole body (a wasm trap is not catchable — a
;; serve died with it). This matcher never dereferences a Class's
;; assignability: it ranks parameter types by NAME (exact, box
;; equivalence, java.lang.Object) over the metadata surface
;; (getMethods/getConstructors) and invokes the single chosen
;; Method/Constructor object. Consequences, all loud: subtype
;; congruence beyond Object (CharSequence, Number, ...) is NOT
;; approximated — it refuses by name as no-applicable-method;
;; varargs-only members likewise. Real member exceptions
;; propagate unwrapped.
;; ------------------------------------------------------------------

(def ^:private box-of
  {"boolean" "java.lang.Boolean" "byte" "java.lang.Byte"
   "char" "java.lang.Character" "short" "java.lang.Short"
   "int" "java.lang.Integer" "long" "java.lang.Long"
   "float" "java.lang.Float" "double" "java.lang.Double"
   "void" "java.lang.Void"})

(def ^:private numeric-names
  #{"byte" "short" "int" "long" "float" "double"
    "java.lang.Byte" "java.lang.Short" "java.lang.Integer"
    "java.lang.Long" "java.lang.Float" "java.lang.Double"})

(def ^:private tower-idx
  {"byte" 0 "java.lang.Byte" 0 "short" 1 "java.lang.Short" 1
   "int" 2 "java.lang.Integer" 2 "long" 3 "java.lang.Long" 3
   "float" 4 "java.lang.Float" 4 "double" 5 "java.lang.Double" 5
   "char" 2 "java.lang.Character" 2})

(defn- rank-param
  "Lower is a better fit. 0 = exact type name (modulo boxing);
   1+d = numeric widening by tower distance d (the caller
   converts — Clojure's numeric interop shape); 15 = null into a
   reference type; 30+d = numeric narrowing by d; 40 =
   java.lang.Object; 99 = no fit."
  [^Class p arg]
  (cond (nil? arg) (if (.isPrimitive p) 99 15)
        (= (.getName p) (.getName (class arg))) 0
        (= (box-of (.getName p)) (.getName (class arg))) 0
        (and (contains? numeric-names (.getName p)) (number? arg)
             (contains? tower-idx (.getName (class arg))))
        (let [pi (tower-idx (.getName p)) ai (tower-idx (.getName (class arg)))]
          (if (>= pi ai) (+ 1 (- pi ai)) (+ 30 (- ai pi))))
        (= (.getName p) "java.lang.Object") 40
        :else 99))

(defn- convert-arg
  "Convert a Number argument to the chosen parameter's numeric
   type; everything else rides as itself."
  [^Class p a]
  (if (and (number? a) (contains? numeric-names (.getName p)))
    (case (.getName p)
      ("long" "java.lang.Long") (long a)
      ("int" "java.lang.Integer") (int a)
      ("short" "java.lang.Short") (short a)
      ("byte" "java.lang.Byte") (byte a)
      ("double" "java.lang.Double") (double a)
      ("float" "java.lang.Float") (float a)
      a)
    a))

(defn- sig-of
  [^String name ^objects params]
  (str name "(" (apply str (interpose "," (map (fn [^Class p] (.getName p)) params))) ")"))

(defn- choose
  "Pick the single best candidate by rank vector; refuse loudly
   on no fit or on a tie. candidates: seq of [member params]."
  [^String what ^String name cands args]
  (let [scored (keep (fn [[m params]]
                       (let [r (mapv rank-param params args)]
                         (when-not (some #{99} r) [r m (sig-of name params)])))
                     cands)]
    (when (empty? scored)
      (throw (ex-info (str "cohost.teavm-sister/no-applicable-method: "
                           what " " name " — no candidate fits the"
                           " argument types by exact/box/Object name"
                           " match (subtype congruence is not"
                           " approximated); candidates seen: "
                           (pr-str (mapv (fn [[_ params]] (sig-of name params)) cands)))
                      {:cohost.teavm-sister/refusal :no-applicable-method
                       :member name})))
    (let [sorted (sort-by first (vals (into {} (map (fn [[r m s]] [s [r m s]]) scored))))
          [best-r _ best-sig] (first sorted)
          tied (filter (fn [[r _ _]] (= r best-r)) sorted)]
      (when (> (count tied) 1)
        (throw (ex-info (str "cohost.teavm-sister/ambiguous-method: "
                             what " " name " — tied candidates "
                             (pr-str (mapv (fn [[_ _ s]] s) tied)))
                        {:cohost.teavm-sister/refusal :ambiguous-method
                         :member name})))
      (second (first sorted)))))

(defn- choose-method
  [^Class cls ^String name args static?]
  (choose (.getName cls) name
          (into []
                (comp (filter (fn [^Method m]
                                (and (= (.getName m) name)
                                     (= (alength (.getParameterTypes m)) (count args))
                                     (= (Modifier/isStatic (.getModifiers m)) (boolean static?))
                                     (not (.isVarArgs m)))))
                      (map (fn [^Method m] [m (.getParameterTypes m)])))
                (.getMethods cls))
          args))

(defn- choose-ctor
  [^Class cls args]
  (choose (.getName cls) "<init>"
          (into []
                (comp (filter (fn [^Constructor c]
                                (= (alength (.getParameterTypes c)) (count args))))
                      (map (fn [^Constructor c] [c (.getParameterTypes c)])))
                (.getConstructors cls))
          args))

(defn- call-method
  [^Method m target args]
  (try (.invoke m target (object-array (mapv convert-arg (.getParameterTypes m) args)))
       (catch InvocationTargetException e (throw (.getCause e)))))

(defn- call-ctor
  [^Constructor c args]
  (try (.newInstance c (object-array (mapv convert-arg (.getParameterTypes c) args)))
       (catch InvocationTargetException e (throw (.getCause e)))))

;; ------------------------------------------------------------------
;; The service.
;; ------------------------------------------------------------------

(defn invoke-member
  "The sister's invoke-member service: one descriptor in, a value
   or {:cohost/handle …} out. Real member exceptions propagate
   (bodies' error channel carries their real class); the
   service's own boundary verdicts are ex-infos whose messages
   lead with their stable tokens (out-of-set / stale-handle /
   unconvertible-argument)."
  [d]
  (case (:op d)
    :census
    {:packages (vec (sort invoke-set-packages))
     :package-count (count invoke-set-packages)
     :classes (vec (sort invoke-set-classes))
     :class-count (count invoke-set-classes)
     :live-handles (handle-count)}

    :construct
    (let [cls (RT/classForName (gate! (:class d)))
          args (mapv unwrap-arg (or (:args d) []))]
      (present (call-ctor (choose-ctor cls args) args)))

    :invoke
    (let [entry (receiver-entry d)
          _ (gate! (:class entry))
          obj (:object entry)
          args (mapv unwrap-arg (or (:args d) []))]
      (present (call-method (choose-method (class obj) (:member d) args false)
                            obj args)))

    :static
    (let [cls (RT/classForName (gate! (:class d)))
          args (mapv unwrap-arg (or (:args d) []))]
      (present (call-method (choose-method cls (:member d) args true)
                            nil args)))

    :field-get
    (if (:static d)
      (let [cls (RT/classForName (gate! (:class d)))]
        (present (.get (.getField cls (:member d)) nil)))
      (let [entry (receiver-entry d)
            _ (gate! (:class entry))]
        (present (.get (.getField (class (:object entry)) (:member d))
                       (:object entry)))))

    :field-set
    (let [v0 (unwrap-arg (first (:args d)))]
      (if (:static d)
        (let [cls (RT/classForName (gate! (:class d)))
              f (.getField cls (:member d))]
          (.set f nil (convert-arg (.getType f) v0)))
        (let [entry (receiver-entry d)
              _ (gate! (:class entry))
              f (.getField (class (:object entry)) (:member d))]
          (.set f (:object entry) (convert-arg (.getType f) v0))))
      {:field-set (:member d)})

    :release
    (let [h (let [r (:receiver d)] (if (map? r) (:cohost/handle r) r))]
      (lookup-handle h)
      (swap! handles dissoc h)
      {:released h})

    (throw (ex-info (str "cohost.teavm-sister/bad-descriptor: unknown :op "
                         (pr-str (:op d)))
                    {:cohost.teavm-sister/refusal :bad-descriptor
                     :descriptor d}))))
