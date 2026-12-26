(ns vs.cohost.sister
  "The route from a VS program to the TeaVM sister: the Java calls outside cohost's shims and VS's own java.* classes,
   answered by real Java classes the sister's seat compiles in (src/engine/sister-c/seat: TeaVM 0.14.1's C target on
   VS's native engine). THE SEAT IS INSIDE THE VS PROCESS (John, 2026-12-18: \"The teavm process is supposed to be
   embedded in the vs process.\"): the native host loads the seat module beside the program and calls it — the vs.host
   bridge's `java` family (src/engine/aot/vs-bridge-java.h): [java open path] once, then [java call line] a request.
   No second process, no port, no socket. The seat module's path is its namespaces' (seat!), VS_SISTER's when set.

   A served class is a VS namespace GenSeat generated beside the module (<seat>.vs-src, GenSeat): it registers the
   class with vs.interop — the constructor and each instance method a call of `construct` / `invoke` here — and
   defines a var a static method (`invoke-static`), so a program's `(C. …)`, `(.m x …)` and `C/m …` reach the seat
   unchanged once it requires the class's namespace. An object of the seat's is a handle here, {:vs-type <its class>
   :vs-sister <id>}, a library's own collection, map, entry, number or text too: it has its class's methods, and seq, count
   and reduce read it as the JVM's do (items). nil, booleans, numbers, chars, strings, keywords, arrays, the JDK's
   collections, dates, UUIDs, files and classes cross by value; an array argument the call changed is changed here too. Any
   other value (a function, a reify, an atom) is held here under a number (held) and Java holds that: a function or an
   object given where Java takes an interface is called back, the call of the seat it happens in waiting for the answer. A
   Java exception is thrown here as its class, its superclasses known to catch; what a callback threw comes out as the same
   object.

   For cohost's hosted code (a library the shims serve) the namespace also fills the adapter's :native-ctor,
   :native-static and :native-method with the same calls, where the shim's misses reach them.

   Labeled distances: one call at a time (the bridge serves the program's main thread); a handle and a held value are kept
   until the program ends (nothing releases them yet); a collection Java answers is a copy, so a change made to it does not
   reach Java; a VS stream crosses as a held value, which Java cannot use as its own class; a class given to Java is one the
   program names or a value's own (GenSeat's classNamed); a JDK class VS has its own of is named sister.<its name>; a Java
   thread calls the program back only while a call of the seat is in hand; a served class's own use of the bridge (its
   sockets) is not served inside the seat (vs-bridge-java.h)."
  (:require [System :as System]
            [vs.host :as host]
            [vs.interop :as i]
            [cohost.adapter :as adapter]
            [clojure.string :as str]
            ;; enc and dec* spell a byte array in base64. MEASURED before (2026-12-25, test/hosts/sister/seat_values.vs): a
            ;; program that did not name Base64 itself stopped at its first byte array, `RUN-TRIP form 4
            ;; java.util.Base64/getDecoder`
            [java.util.Base64]
            ;; sets the hook a collection of Java's is read through (" vs-jview"), which the seat's objects then join below
            [java.util.AbstractCollection]
            [java.util.Date]
            [java.util.UUID]
            [java.io.File]))

(def ^:private opened (atom false))
(def ^:private seat-at (atom nil))
(defn seat! "the seat module's path, as the namespaces GenSeat writes beside it name it" [path] (reset! seat-at path))

(defn- env [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))

(defn- open! []
  (let [seat (or (env "VS_SISTER") @seat-at
                 (throw (ex-info "vs.cohost.sister: no seat: VS_SISTER names none (a seat is GenSeat's dispatch over seat/SisterSeat.java on TeaVM's C target)"
                                 {:cohost/unsupported "the TeaVM sister"})))]
    (when-not (contains? (host/served) :java)
      (throw (ex-info "vs.cohost.sister: this host serves no java family (the native host's vs-bridge-java.h)"
                      {:cohost/unsupported "the TeaVM sister"})))
    (host/value! [:java :open seat])
    (reset! opened true)))

(defn- escape [s]
  (-> s (str/replace "\\" "\\\\") (str/replace "\t" "\\t") (str/replace "\n" "\\n") (str/replace "\r" "\\r")))

(defn- unescape [s]
  (if-not (str/index-of s "\\")
    s
    (loop [i 0 out []]
      (if (>= i (count s))
        (apply str out)
        (let [c (subs s i (inc i))]
          (if (and (= c "\\") (< (inc i) (count s)))
            (let [d (subs s (inc i) (+ i 2))]
              (recur (+ i 2) (conj out (case d "t" "\t" "n" "\n" "r" "\r" d))))
            (recur (inc i) (conj out c))))))))

(defn sister-object? [x] (and (map? x) (contains? x :vs-sister)))

;; ── the VS values Java holds ─────────────────────────────────────────────────

(def ^:private held (atom {:next 1 :values {} :fns {}}))

(defn- hold!
  "the number Java knows `x` by; a function given again keeps its number, so a listener added is the listener removed"
  [x]
  (or (when (fn? x) (get (:fns @held) x))
      (let [id (:next (swap! held update :next inc))]
        (swap! held (fn [h] (cond-> (assoc-in h [:values id] x) (fn? x) (assoc-in [:fns x] id))))
        id)))

(defn- held-value [id] (get (:values @held) id))

;; ── a value as the protocol's fields (SisterSeat.java) ──────────────────────────────

(declare enc)

(defn- enc-all [head xs] (into [head] (mapcat enc) xs))

(defn- enc [x]
  (cond (nil? x) ["_"]
        (true? x) ["T"]
        (false? x) ["F"]
        (string? x) [(str "s" (escape x))]
        (sister-object? x) [(str "h" (:vs-sister x))]
        (char? x) [(str "c" (escape (str x)))]
        (keyword? x) [(str "k" (escape (subs (str x) 1)))]
        (or (fn? x) (var? x)) [(str "f" (hold! x))]
        :else
        (let [c (i/class-name-of x)]
          (case c
            "java.lang.Long" [(str "l" x)]
            "java.lang.Class" [(str "C" (escape (:name x)))]
            "java.lang.Double" [(str "d" (cond (= x ##Inf) "Infinity" (= x ##-Inf) "-Infinity" (not= x x) "NaN" :else x))]
            ("clojure.lang.BigInt" "java.math.BigInteger") [(str "n" x)]
            "java.math.BigDecimal" [(str "N" x)]
            "[B" [(str "B" (i/invoke (java.util.Base64/getEncoder) "encodeToString" x))]
            ("[Z" "[C" "[S" "[I" "[J" "[F" "[D") (enc-all (str "a" (subs c 1) (alength x)) (seq x))
            "clojure.lang.MapEntry" (enc-all "y" x)
            "java.util.Date" [(str "D" (i/invoke x "getTime"))]
            "java.util.UUID" [(str "U" x)]
            "java.io.File" [(str "P" (escape (i/invoke x "getPath")))]
            (cond (str/starts-with? c "[") (enc-all (str "aL" (alength x)) (seq x))
                  (record? x) [(str "o" (hold! x))]
                  (and (map? x) (not (contains? x :vs-type))) (enc-all (str "m" (count x)) (mapcat identity x))
                  (set? x) (enc-all (str "e" (count x)) x)
                  (sequential? x) (enc-all (str "v" (count x)) x)
                  :else [(str "o" (hold! x))])))))

(defn- fields-of [line]
  (loop [from 0 out []]
    (let [i (str/index-of line "\t" from)]
      (if (nil? i) (conj out (subs line from)) (recur (inc i) (conj out (subs line from i)))))))

(declare dec* call! invoke)

(def ^:private of-object
  (into {} (map (fn [m] [m (fn [this & args] (invoke this m args))])) ["toString" "hashCode" "equals"]))

(defn- learn!
  "registers `cls`, the class of the seat's object `id` where no namespace of the seat's did (a library's own class the
   program does not name): a class of the served types the object is an instance of, whose methods it has"
  [id cls]
  (let [names (call! ["Q" (str "h" id)] [])
        iface? (fn [n] (:interface (i/class-info n)))]
    (i/register-class! cls {:super (or (first (remove iface? names)) "java.lang.Object")
                            :interfaces (vec (filter iface? names))
                            :methods of-object})))

(defn- dec-n "`n` values of the fields `f` from `at`: [[value …] at']" [f at n]
  (loop [n n at at out []]
    (if (= n 0) [out at] (let [[v at] (dec* f at)] (recur (dec n) at (conj out v))))))

(defn- array-of [k xs]
  (case k "Z" (boolean-array xs) "C" (char-array xs) "S" (short-array xs) "I" (int-array xs) "J" (long-array xs)
    "F" (float-array xs) "D" (double-array xs) (object-array xs)))

(defn- dec*
  "the value at field `at` of `f`: [value at']"
  [f at]
  (let [t (nth f at) at (inc at) v (subs t 1)]
    (case (subs t 0 1)
      "_" [nil at]
      "T" [true at]
      "F" [false at]
      "l" [(parse-long v) at]
      "d" [(case v "Infinity" ##Inf "-Infinity" ##-Inf "NaN" ##NaN (parse-double v)) at]
      "s" [(unescape v) at]
      "c" [(first (unescape v)) at]
      "k" [(keyword (unescape v)) at]
      "C" [(i/class-for (unescape v)) at]
      "n" [(bigint v) at]
      "N" [(bigdec v) at]
      "B" [(i/invoke (java.util.Base64/getDecoder) "decode" v) at]
      "D" [(i/construct "java.util.Date" (parse-long v)) at]
      "U" [(java.util.UUID/fromString v) at]
      "P" [(i/construct "java.io.File" (unescape v)) at]
      "h" (let [c (str/index-of v ":") id (parse-long (subs v 0 c)) cls (subs v (inc c))]
            ;; a class known by name alone is some served class's ancestor (vs/seat/classes.vs)
            (when-not (get (:methods (i/class-info cls)) "toString") (learn! id cls))
            [{:vs-type cls :vs-sister id} at])
      ("f" "o") [(held-value (parse-long v)) at]
      "v" (dec-n f at (parse-long v))
      "y" (let [[[k x] at] (dec-n f at 2)] [(vs.core/rt-map-entry k x) at])
      "e" (let [[xs at] (dec-n f at (parse-long v))] [(set xs) at])
      "m" (let [[xs at] (dec-n f at (* 2 (parse-long v)))] [(apply hash-map xs) at])
      "a" (let [[xs at] (dec-n f at (parse-long (subs v 1)))] [(array-of (subs v 0 1) xs) at])
      (throw (ex-info (str "vs.cohost.sister: the seat answered a value this side does not read: " t) {:token t})))))

;; ── a call, and the callbacks it makes ─────────────────────────────────────────

(defn- known!
  "registers a Java exception's class and superclasses (`names`, nearest first) where nothing has, so catch and instance?
   know what it extends"
  [names]
  (doseq [[c sup] (map vector names (rest names))]
    (when-not (i/class-info c) (i/register-class! c {:super sup :interfaces []}))))

(defn- thrown "the Java exception of an answer `f`, as this side throws it" [f]
  (let [cls (nth f 1) m (nth f 2) h (nth f 3 "_") sups (nth f 4 "")]
    (known! (into [cls] (remove (fn [x] (= x "")) (str/split sups #","))))
    (cond-> (i/throwable cls (when-not (= m "_") (unescape (subs m 1))))
      (not= h "_") (assoc :vs-sister (parse-long (subs h 1))))))

(defn- has-method? [x m]
  (or (i/find-method (i/class-name-of x) m)
      (when-let [v (vs.core/rt-var-find " vs-dot-method")] (v x m))))

(defn- called-back
  "the program's answer to a callback `f`: `? <object> <method> <n> <arg>…`"
  [f]
  (try
    (let [x (held-value (parse-long (subs (nth f 1) 1)))
          m (unescape (nth f 2))
          args (first (dec-n f 4 (parse-long (nth f 3))))
          is (fn [v] (into ["K" "="] (enc v)))]
      (cond (= m "") (is (apply x args))
            (has-method? x m) (is (i/invoke* x m args))
            (= m "toString") (is (str x))
            (= m "hashCode") (is (hash x))
            (= m "equals") (is (= x (first args)))
            :else ["K" "?"]))
    (catch :default e
      ["K" "!" (str (hold! e)) (escape (str (i/class-name-of e))) (escape (str (ex-message e)))])))

(defn- write-back! "an array argument's elements as the call left them" [args f at]
  (loop [at at]
    (when (< at (count f))
      (let [a (nth args (parse-long (nth f (inc at)))) [v next] (dec* f (+ at 2))]
        (when (and a (not (sequential? a))) (dotimes [k (alength a)] (aset a k (aget v k))))
        (recur next)))))

(defn- call!
  "one request to the seat — `fields` (the op and its names) then the encoded `args` — and its answer's value"
  [fields args]
  (when-not @opened (open!))
  (loop [line (str/join "\t" (into (vec fields) (mapcat enc) args))]
    (let [f (fields-of (host/value! [:java :call line]))]
      (case (first f)
        "=" (let [[v at] (dec* f 1)] (write-back! (vec args) f at) v)
        "?" (recur (str/join "\t" (called-back f)))
        "^" (throw (held-value (parse-long (nth f 1))))
        (throw (thrown f))))))

(defn construct "`(C. args…)` of a served class" [cls args] (call! ["N" cls] args))
(defn invoke-static "`(C/m args…)` of a served class" [cls m args] (call! ["S" cls m] args))
(defn static-field "`C/FIELD` of a served class" [cls f] (call! ["G" cls f] []))
(defn invoke "`(.m obj args…)` of a seat object" [obj m args] (call! ["M" (str "h" (:vs-sister obj)) m] args))

;; ── an object of the seat's as Clojure's seq reads it ────────────────────────────────

(defn- chunks "the rest of a seat iterator's items, lazily, 32 a call" [it]
  (lazy-seq
   (let [xs (call! ["T" (str "h" (:vs-sister it))] [])]
     (if (= 32 (count xs))
       (concat xs (chunks it))
       (do (call! ["R" (str "h" (:vs-sister it))] []) (seq xs))))))

(defn items
  "a map's entries or a collection's elements, any other Iterable's lazily; an object that is none of them itself"
  [x]
  (let [r (call! ["I" (str "h" (:vs-sister x))] [])]
    (cond (nil? r) x (sister-object? r) (chunks r) :else r)))

(let [was (vs.core/rt-var-find " vs-jview")]
  (vs.core/rt-var-set! " vs-jview"
                       (fn [c] (cond (sister-object? c) (items c) (nil? was) c :else (was c)))))

(defn install!
  "fills the adapter's :native-ctor, :native-static and :native-method with the seat's calls where VS_SISTER names a
   seat (a :native-method of another host value stays the one installed); the merged adapter"
  []
  (when (env "VS_SISTER")
    (let [cur (adapter/current) nm (:native-method cur)]
      (adapter/install! (assoc cur
                               :native-ctor (fn [c] (fn [& args] (construct (str c) args)))
                               :native-static (fn [c m] (fn [& args] (invoke-static (str c) (str m) args)))
                               :native-method (fn [x m] (if (sister-object? x)
                                                          (fn [x & args] (invoke x (str m) args))
                                                          (when nm (nm x m)))))))))

(install!)
