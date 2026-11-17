;; Compile the cohost battery at build time. Each case's forms are
;; evaluated, so their classes land on disk, and a case-N function is
;; compiled whose body is those forms. A later run invokes case-N. It
;; does not read the case text and it does not call Compiler/eval.
(ns gen-battery-aot
  (:require [clojure.java.io :as io]
            [cohost.hosts.jvm]
            [cohost.boot :as boot]
            [cohost.battery :as battery])
  (:import [java.io StringReader PushbackReader]
           [java.security MessageDigest]))

(def ^:private out-dir "multi-bodied/route2-teavm/battery-aot")

(defn- sha256-hex [^String s]
  (let [d (.digest (MessageDigest/getInstance "SHA-256") (.getBytes s "UTF-8"))]
    (apply str (map #(format "%02x" (bit-and % 255)) d))))

(defn- read-all [s]
  (let [r (PushbackReader. (StringReader. s))]
    (loop [out []]
      (let [f (read {:eof ::eof :read-cond :allow :features #{:clj}} r)]
        (if (= f ::eof) out (recur (conj out f)))))))

(defn- flatten-top [forms]
  (mapcat (fn [f]
            (if (and (seq? f) (= (first f) 'do))
              (flatten-top (rest f))
              [f]))
          forms))

(defn- compile-form! [form]
  (boot/eval-str (binding [*print-meta* true] (pr-str form))))

(defn- calls-eval? [form]
  (let [hit (atom false)]
    (clojure.walk/postwalk
     (fn [x]
       (when (and (seq? x) (symbol? (first x))
                  (contains? #{"eval" "eval-str"} (name (first x))))
         (reset! hit true))
       x)
     form)
    @hit))

(defn- munge-name [s]
  (.replace s "-" "_"))

(defn- one-case [i label src expected]
  (let [cid (sha256-hex src)
        fname (symbol (str "case-" i))
        ;; The battery's own reader and session. *compile-files* writes
        ;; the classes. The case function returns the value.
        v (boot/eval-str src)
        vf (compile-form! (list 'defn fname [] (list 'quote v)))
        cname (.getName (class @vf))]
    {:i i :label label :cid cid :class cname :expected expected}))

(defn- emit []
  (.mkdirs (io/file out-dir))
  (let [w (java.io.PrintWriter. "/tmp/boot-log.txt")]
    (binding [*out* w] (boot/boot! {:root "/tmp/clj-src"}))
    (.close w))
  (boot/make-user-ns!)
  (binding [*compile-files* true
            *compile-path* out-dir]
    (compile-form! '(ns cohost.battery-cases
                      (:require [clojure.set]
                                [clojure.string]
                                [clojure.walk]
                                [cohost.boot]
                                [cohost.rewrite]
                                [cohost.scan])))
    (let [rows (mapv (fn [i row] (one-case i (first row) (second row) (nth row 2)))
                     (range) battery/cases)]
      (spit (str out-dir "/registry.edn") (pr-str rows))
      (println "battery classes" (count rows) "->" out-dir))))

(defn -main [& _] (emit))

(-main)
