;; SIS-1 FALSIFIER PROBE (PROOF LANE C, sister-seat Phase 3)
;; One question: inside a fork-built image, can code reflect ARBITRARY
;; members -- a method/constructor on a class that is not part of the
;; compiled battery/body surface (java.util.ArrayList stands in for an
;; arbitrary java-lib class) -- or is reflection bounded to a registered
;; scope? Arms are ordered so each failure names its own locus:
;;   retention (method body present in the image) is proven by a DIRECT
;;   hinted call (AL-DIRECT) before the reflective arm (AL-REFL) runs;
;;   AL-REFL prints a STEP line per stage (forName / ctor / getMethod /
;;   invoke) so the failing stage is the locus. The CENSUS arm prints
;;   Class.getMethods().length per class as metadata-scope evidence.
;; The reflection API itself is called with type hints (direct compiled
;; calls) -- the strongest form of the assumption. One Reflector arm
;; (REFLECTOR-STR) covers the shape compiled Clojure interop emits.
;;
;; R1 PRE-STEP RE-RUN (LANE D, 2026-11-13): same probe + one arm,
;; AL-REFL-ONLY, against the WIDENED supplier. The added arm invokes
;; members with no direct caller anywhere in the programme jars
;; (ensureCapacity/trimToSize on ArrayList; constant-pool census:
;; clojure-1.12.0.jar has zero hits for either name, the classlib only
;; TArrayList's own class file and other classes' own same-named
;; methods) -- it separates "the supplier scope admitted the member"
;; from "the member was retained anyway because code calls it".
(ns sis1probe
  (:gen-class)
  (:import [java.lang.reflect Method Constructor]))

(defn- report [arm thunk]
  (try
    (println (str "SIS1 " arm " OK " (thunk)))
    (catch Throwable t
      (println (str "SIS1 " arm " FAIL " (.getName (class t)) ": " (.getMessage t))))))

(defn- step [arm stage thunk]
  (try
    (let [v (thunk)]
      (println (str "SIS1 " arm " STEP " stage " OK " v))
      v)
    (catch Throwable t
      (println (str "SIS1 " arm " STEP " stage " FAIL " (.getName (class t)) ": " (.getMessage t)))
      (throw t))))

(defn- census [cname]
  (report (str "CENSUS-" cname)
          #(let [^Class c (Class/forName cname)]
             (str "methods=" (alength (.getMethods c))
                  " declared=" (alength (.getDeclaredMethods c))
                  " ctors=" (alength (.getConstructors c))))))

(defn- str-refl []
  (report "STR-REFL"
          #(let [^Class c (Class/forName "java.lang.String")
                 ^Method m (.getMethod c "substring"
                                       (into-array Class [Integer/TYPE Integer/TYPE]))]
             (.invoke m "hello world" (object-array [(int 6) (int 11)])))))

(defn- sb-refl []
  (report "SB-REFL-CTOR"
          #(let [^Class c (Class/forName "java.lang.StringBuilder")
                 ^Constructor ctor (.getConstructor c (into-array Class [String]))
                 sb (.newInstance ctor (object-array ["ab"]))
                 ^Method app (.getMethod c "append" (into-array Class [String]))
                 sb2 (.invoke app sb (object-array ["c"]))
                 ^Method ts (.getMethod c "toString" (into-array Class []))]
             (.invoke ts sb2 (object-array [])))))

(defn- al-direct []
  (report "AL-DIRECT"
          #(let [^java.util.ArrayList al (java.util.ArrayList.)]
             (.add al "x")
             (.add al "y")
             (.size al))))

(defn- al-refl []
  (try
    (let [^Class c (step "AL-REFL" "forName" #(Class/forName "java.util.ArrayList"))
          ^Constructor ctor (step "AL-REFL" "getConstructor"
                                   #(.getConstructor c (into-array Class [])))
          al (step "AL-REFL" "newInstance" #(.newInstance ctor (object-array [])))
          ^Method add (step "AL-REFL" "getMethod-add"
                            #(.getMethod c "add" (into-array Class [Object])))]
      (step "AL-REFL" "invoke-add" #(.invoke add al (object-array ["z"])))
      (let [^Method size (step "AL-REFL" "getMethod-size"
                               #(.getMethod c "size" (into-array Class [])))]
        (step "AL-REFL" "invoke-size" #(.invoke size al (object-array [])))))
    (catch Throwable t
      (println (str "SIS1 AL-REFL FAIL (at step above) " (.getName (class t)))))))

(defn- al-refl-only []
  (try
    (let [^Class c (step "AL-REFL-ONLY" "forName" #(Class/forName "java.util.ArrayList"))
          ^Constructor ctor (step "AL-REFL-ONLY" "getConstructor"
                                   #(.getConstructor c (into-array Class [])))
          al (step "AL-REFL-ONLY" "newInstance" #(.newInstance ctor (object-array [])))
          ^Method add (step "AL-REFL-ONLY" "getMethod-add"
                            #(.getMethod c "add" (into-array Class [Object])))]
      (step "AL-REFL-ONLY" "invoke-add" #(.invoke add al (object-array ["p"])))
      (step "AL-REFL-ONLY" "invoke-add" #(.invoke add al (object-array ["q"])))
      (let [^Method ec (step "AL-REFL-ONLY" "getMethod-ensureCapacity"
                             #(.getMethod c "ensureCapacity" (into-array Class [Integer/TYPE])))]
        (step "AL-REFL-ONLY" "invoke-ensureCapacity" #(.invoke ec al (object-array [(int 100)]))))
      (let [^Method ts (step "AL-REFL-ONLY" "getMethod-trimToSize"
                             #(.getMethod c "trimToSize" (into-array Class [])))]
        (step "AL-REFL-ONLY" "invoke-trimToSize" #(.invoke ts al (object-array []))))
      (let [^Method size (step "AL-REFL-ONLY" "getMethod-size"
                               #(.getMethod c "size" (into-array Class [])))]
        (step "AL-REFL-ONLY" "invoke-size" #(.invoke size al (object-array [])))))
    (catch Throwable t
      (println (str "SIS1 AL-REFL-ONLY FAIL (at step above) " (.getName (class t)))))))

(defn- pv-refl []
  (report "PV-REFL"
          #(let [^Class c (Class/forName "clojure.lang.PersistentVector")
                 ^Method m (.getMethod c "count" (into-array Class []))]
             (.invoke m [1 2 3] (object-array [])))))

(defn- reflector-str []
  (report "REFLECTOR-STR"
          #(clojure.lang.Reflector/invokeInstanceMethod
            "hello world" "substring" (object-array [(int 6) (int 11)]))))

(defn- zip-refl []
  (try
    (let [^Class c (step "ZIP-REFL" "forName" #(Class/forName "java.util.zip.CRC32"))
          ^Constructor ctor (step "ZIP-REFL" "getConstructor"
                                   #(.getConstructor c (into-array Class [])))
          crc (step "ZIP-REFL" "newInstance" #(.newInstance ctor (object-array [])))
          ^Method upd (step "ZIP-REFL" "getMethod-update"
                            #(.getMethod c "update" (into-array Class [Integer/TYPE])))]
      (step "ZIP-REFL" "invoke-update" #(.invoke upd crc (object-array [(int 65)])))
      (let [^Method gv (step "ZIP-REFL" "getMethod-getValue"
                             #(.getMethod c "getValue" (into-array Class [])))]
        (step "ZIP-REFL" "invoke-getValue" #(.invoke gv crc (object-array [])))))
    (catch Throwable t
      (println (str "SIS1 ZIP-REFL FAIL (at step above) " (.getName (class t)))))))

(defn -main [& _args]
  (println "SIS1 PROBE START")
  (census "java.lang.String")
  (census "java.lang.StringBuilder")
  (census "java.util.ArrayList")
  (census "clojure.lang.PersistentVector")
  (str-refl)
  (sb-refl)
  (reflector-str)
  (pv-refl)
  (al-direct)
  (al-refl)
  (al-refl-only)
  (zip-refl)
  (println "SIS1 PROBE END"))
