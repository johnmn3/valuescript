(ns vs.cohost.sister
  "The route from a VS program to the TeaVM sister: the Java calls outside cohost's shims and VS's own java.* classes,
   answered by real Java classes the sister's seat compiles in (src/engine/sister-c/seat: TeaVM 0.14.1's C target on
   VS's native engine). The seat is a separate program on the native host; this namespace starts it on the first call
   (VS_SISTER: the seat module GenSeat and TeaVM built; VS_SISTER_CMD: the host command that runs it, default `vs-aot --host`),
   reads the port it prints and keeps one loopback connection to it for the program's life.

   A served class is a VS namespace GenSeat generated beside the module (<seat>.vs-src, GenSeat): it registers the
   class with vs.interop — the constructor and each instance method a call of `construct` / `invoke` here — and
   defines a var a static method (`invoke-static`), so a program's `(C. …)`, `(.m x …)` and `C/m …` reach the seat
   unchanged once it requires the class's namespace. An object of the seat's is a handle here, {:vs-type <its served
   class> :vs-sister <id>}; strings, numbers, booleans, chars and nil cross by value. A Java exception the seat's
   class throws is thrown here as that class (vs.interop/throw!), its message the seat's.

   For cohost's hosted code (a library the shims serve) the namespace also fills the adapter's :native-ctor,
   :native-static and :native-method with the same calls, where the shim's misses reach them.

   Labeled distances: one connection, one call at a time (the bridge's loader runs one thread); handles are kept by the
   seat until the program ends (nothing releases them yet); a static field (C/FIELD) is not generated; a JDK class is
   the shims' (GenSeat reads members from the JVM it runs on, whose JDK is newer than TeaVM's classlib)."
  (:require [System :as System]
            [vs.host :as host]
            [vs.interop :as i]
            [cohost.adapter :as adapter]
            [clojure.string :as str]))

(def ^:private conn (atom nil))

(defn- env [k] (let [v (System/getenv k)] (when (and v (not= v "")) v)))

(defn- read-line!
  "the next line the connection or pipe `h` carries, from the buffer `buf` (an atom of text) and further reads; nil at
   its end"
  [h buf]
  (loop []
    (let [t @buf i (str/index-of t "\n")]
      (if i
        (do (reset! buf (subs t (inc i))) (subs t 0 i))
        (let [d (host/net-read h 65536 :text)]
          (if (nil? d)
            nil
            (do (swap! buf str d) (recur))))))))

(defn- start! []
  (let [seat (or (env "VS_SISTER")
                 (throw (ex-info "vs.cohost.sister: no seat: VS_SISTER names none (a seat is GenSeat's dispatch over seat/SisterSeat.java on TeaVM's C target)"
                                 {:cohost/unsupported "the TeaVM sister"})))
        argv (conj (vec (remove (fn [s] (= s "")) (str/split (or (env "VS_SISTER_CMD") "vs-aot --host") #" "))) seat)
        p (host/proc-open argv {:in :null :out :pipe})
        out (atom "")
        port (loop []
               (let [l (read-line! (:out p) out)]
                 (cond (nil? l) (throw (ex-info (str "vs.cohost.sister: the seat ended before it listened: " (str/join " " argv))
                                                {:cohost/unsupported "the TeaVM sister"}))
                       (str/starts-with? l "SEAT ") (parse-long (subs l 5))
                       :else (recur))))
        h (host/net-connect "127.0.0.1" port)
        c {:h h :buf (atom "") :proc (:id p)}]
    (reset! conn c)
    c))

(defn- escape [s]
  (-> s (str/replace "\\" "\\\\") (str/replace "\t" "\\t") (str/replace "\n" "\\n") (str/replace "\r" "\\r")))

(defn- unescape [s]
  (loop [i 0 out []]
    (if (>= i (count s))
      (apply str out)
      (let [c (subs s i (inc i))]
        (if (and (= c "\\") (< (inc i) (count s)))
          (let [d (subs s (inc i) (+ i 2))]
            (recur (+ i 2) (conj out (case d "t" "\t" "n" "\n" "r" "\r" d))))
          (recur (inc i) (conj out c)))))))

(defn sister-object? [x] (and (map? x) (contains? x :vs-sister)))

(defn- enc [x]
  (cond (nil? x) "_"
        (true? x) "T"
        (false? x) "F"
        (sister-object? x) (str "h" (:vs-sister x))
        (integer? x) (str "l" x)
        (number? x) (str "d" x)
        (string? x) (str "s" (escape x))
        (char? x) (str "s" (escape (str x)))
        (keyword? x) (str "s" (escape (name x)))
        :else (throw (ex-info (str "vs.cohost.sister: " (pr-str x) " cannot cross to the seat (a string, number, boolean, char, nil or a seat object)")
                              {:value x}))))

(defn- dec* [t]
  (if (= t "_")
    nil
    (let [k (subs t 0 1) v (subs t 1)]
      (case k
        "T" true
        "F" false
        "l" (parse-long v)
        "d" (parse-double v)
        "s" (unescape v)
        "h" (let [c (str/index-of v ":")] {:vs-type (subs v (inc c)) :vs-sister (parse-long (subs v 0 c))})
        (throw (ex-info (str "vs.cohost.sister: the seat answered a value this side does not read: " t) {:token t}))))))

(defn- call!
  "one request to the seat — `fields` (the op and its names) then the encoded `args` — and its answer's value"
  [fields args]
  (let [c (or @conn (start!))
        line (str (str/join "\t" (concat fields (map enc args))) "\n")]
    (host/net-write (:h c) line :text)
    (let [a (or (read-line! (:h c) (:buf c))
                (throw (ex-info "vs.cohost.sister: the seat closed the connection" {:request fields})))
          f (loop [from 0 out []]
              (let [i (str/index-of a "\t" from)]
                (if (nil? i) (conj out (subs a from)) (recur (inc i) (conj out (subs a from i))))))]
      (if (= (first f) "=")
        (dec* (second f))
        (i/throw! (nth f 1) (unescape (nth f 2 "")))))))

(defn construct "`(C. args…)` of a served class" [cls args] (call! ["N" cls] args))
(defn invoke-static "`(C/m args…)` of a served class" [cls m args] (call! ["S" cls m] args))
(defn invoke "`(.m obj args…)` of a seat object" [obj m args] (call! ["M" (str "h" (:vs-sister obj)) m] args))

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
