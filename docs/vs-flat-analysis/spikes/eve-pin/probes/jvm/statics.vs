(ns jvmprobe.statics
  "The JVM statics and constructors the branch ValueScript reads of eve's flat code names (tables/flat-jvm-census.md),
   one call each, less the Double/ and Float/ statics (their own probe). The LINK's `unresolved callee` rows are the
   measurement; the run is not expected to finish. A measurement probe (lane M eve-pin), not product code."
  (:import [java.util Arrays ArrayList HashMap ArrayDeque]
           [java.io ByteArrayOutputStream ByteArrayInputStream File]))

(defn t [nm f]
  (println (str "JVM " nm " -> " (try (pr-str (f)) (catch Throwable e (str "THREW " (.getMessage e)))))))

(t "System/arraycopy" (fn [] (let [a (byte-array [1 2 3]) b (byte-array 3)] (System/arraycopy a 0 b 0 3) (vec b))))
(t "Arrays/copyOf" (fn [] (vec (Arrays/copyOf (byte-array [1 2 3]) 5))))
(t "Arrays/copyOfRange" (fn [] (vec (Arrays/copyOfRange (byte-array [1 2 3 4]) 1 3))))
(t "Arrays/fill" (fn [] (let [a (long-array 3)] (Arrays/fill a 7) (vec a))))
(t "java.util.Arrays/sort" (fn [] (let [a (long-array [3 1 2])] (java.util.Arrays/sort a) (vec a))))
(t "Arrays/binarySearch" (fn [] (Arrays/binarySearch (long-array [1 3 5 7]) 5)))
(t "Integer/bitCount" (fn [] (Integer/bitCount 255)))
(t "Long/MAX_VALUE" (fn [] Long/MAX_VALUE))
(t "Integer/MAX_VALUE" (fn [] Integer/MAX_VALUE))
(t "Integer/MIN_VALUE" (fn [] Integer/MIN_VALUE))
(t "Class/forName" (fn [] (str (Class/forName "java.lang.String"))))
(t "MessageDigest/getInstance" (fn [] (let [md (java.security.MessageDigest/getInstance "SHA-256")] (alength (.digest md (byte-array 0))))))
(t "ArrayList." (fn [] (let [l (ArrayList.)] (.add l 1) (.add l 2) [(.size l) (.get l 1)])))
(t "HashMap." (fn [] (let [m (HashMap.)] (.put m "a" 1) [(.containsKey m "a") (.get m "a") (.size m)])))
(t "ArrayDeque." (fn [] (let [d (ArrayDeque.)] (.push d 1) (.push d 2) [(.pop d) (.isEmpty d)])))
(t "ByteArrayOutputStream." (fn [] (let [o (ByteArrayOutputStream.)] (.write o (byte-array [1 2 3]) 0 3) (alength (.toByteArray o)))))
(t "clojure.lang.MapEntry." (fn [] (let [e (clojure.lang.MapEntry. :a 1)] [(key e) (val e)])))
(t "clojure.lang.SeqIterator." (fn [] (let [it (clojure.lang.SeqIterator. (seq [1 2]))] [(.hasNext it) (.next it)])))
(t "Long." (fn [] (Long. 5)))
(t "Integer." (fn [] (Integer. 5)))
(t "String. bytes" (fn [] (String. (byte-array [104 105]) "UTF-8")))
(t "IndexOutOfBoundsException." (fn [] (throw (IndexOutOfBoundsException. "x"))))
(t "IllegalStateException." (fn [] (throw (IllegalStateException. "x"))))
(t "UnsupportedOperationException." (fn [] (throw (UnsupportedOperationException. "x"))))
(println "JVM statics probe: reached the end")
