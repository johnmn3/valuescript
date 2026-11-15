(ns pkt-a6c-format-exceptions-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.IllegalFormatException]
            [java.util.FormatterClosedException]))

;; UP1 A6c — the java.util.IllegalFormatException family clojure.core/format (packet C1) throws: the JDK's getMessage
;; texts (the `format` rows assert (class e) and (.getMessage e)), the getters, and the hierarchy a catch walks.
;; Requiring IllegalFormatException alone registers every subclass.

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))
(defn ex
  ([cls] (i/construct (str "java.util." cls)))
  ([cls a] (i/construct (str "java.util." cls) a))
  ([cls a b] (i/construct (str "java.util." cls) a b)))

(deftest messages
  (is (= "F != java.lang.String"
         (ex-message (ex "IllegalFormatConversionException" "F" (i/class-for "java.lang.String")))))
  (is (= "Conversion = 'w'" (ex-message (ex "UnknownFormatConversionException" "w"))))
  (is (= "Format specifier '%s'" (ex-message (ex "MissingFormatArgumentException" "%s"))))
  (is (= "Conversion = d, Flags = #" (ex-message (ex "FormatFlagsConversionMismatchException" "#" "d"))))
  (is (= "2" (ex-message (ex "IllegalFormatPrecisionException" 2))))
  (is (= "5" (ex-message (ex "IllegalFormatWidthException" 5))))
  (is (= "Flags = '-0'" (ex-message (ex "IllegalFormatFlagsException" "-0"))))
  (is (= "%-s" (ex-message (ex "MissingFormatWidthException" "%-s"))))
  (is (= "Flags = '--'" (ex-message (ex "DuplicateFormatFlagsException" "--"))))
  (is (= "Flags = q" (ex-message (ex "UnknownFormatFlagsException" "q"))))
  (is (= "Code point = 0x110000" (ex-message (ex "IllegalFormatCodePointException" 1114112))))
  (is (= "Illegal format argument index = 0" (ex-message (ex "IllegalFormatArgumentIndexException" 0)))))

(deftest getters
  (let [e (ex "IllegalFormatConversionException" "F" (i/class-for "java.lang.String"))]
    (is (= ["F" (i/class-for "java.lang.String")] [(inv e "getConversion") (inv e "getArgumentClass")])))
  (is (= ["#" "d"] (let [e (ex "FormatFlagsConversionMismatchException" "#" "d")] [(inv e "getFlags") (inv e "getConversion")])))
  (is (= 3 (inv (ex "IllegalFormatPrecisionException" 3) "getPrecision"))))

(deftest hierarchy
  (testing "every subclass is an IllegalFormatException, an IllegalArgumentException, a RuntimeException"
    (doseq [e [(ex "IllegalFormatPrecisionException" 2) (ex "UnknownFormatConversionException" "w")
               (ex "MissingFormatArgumentException" "%s") (ex "IllegalFormatArgumentIndexException" 0)]]
      (is (= [true true true]
             [(i/instance-of? "java.util.IllegalFormatException" e)
              (i/instance-of? "java.lang.IllegalArgumentException" e)
              (i/instance-of? "java.lang.RuntimeException" e)]))))
  (is (= "java.util.IllegalFormatPrecisionException"
         (try (throw (ex "IllegalFormatPrecisionException" 2)) (catch :default e (i/class-name-of e)))))
  (is (= true (i/instance-of? "java.lang.IllegalStateException" (ex "FormatterClosedException")))))
