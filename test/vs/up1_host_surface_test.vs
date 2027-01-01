(ns up1-host-surface-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 wave-2 host-surface: the dot form against the JDK's String / Var / protocol surface, Clojure 1.12
;; semantics. Every assertion is a red UP1 row's own expectation — c0307 c0308 c1676 c1677 c3868 c5865 c6244
;; c6252 c6283 c6312; the row texts live in vendor/jolt-conformance/corpus.edn. Before this work each of
;; these trapped (a wasm `unreachable` no try can catch), tripped the link (RUN-TRIP), answered nil where the
;; JVM throws, or threw the reflector's miss where the member exists. The fixes: program_runtime.vs's
;; str_needle (a nil or wrong-typed string-method argument throws the JDK's exception, an int needle is a
;; char search), the analyzer's routing of (.substring s …) to vs.core/char-subs and of the 3-arg
;; (.indexOf s x from) / (.lastIndexOf s x from) to vs.core's JVM-exact helpers, the var arm in the get path
;; (a var's public fields ns and sym), the protocol dot-method index behind vs.interop/invoke*, and the
;; bare-class table (analyzer_scope.vs's bare-class-name + vs-wasm-leg's BARE_CLASSES) that resolves a simple
;; class name the way the corpus's oracle does. Thunks are (fn [] …), never #(…), per the house style.

(def vfld 7)

(deftest var-public-fields
  ;; c0307: (.-ns v) and (.-sym v) read the var's public fields, as (.ns v) and (.sym v) already did
  (is (= [true true "vfld"]
         [(= (.ns (var vfld)) (.-ns (var vfld)))
          (= (.sym (var vfld)) (.-sym (var vfld)))
          (name (.-sym (var vfld)))])))

(deftest var-missing-field-is-the-reflectors-miss
  ;; c0308: a member a var does not have is Clojure's "No matching field found", not a silent nil
  (is (= "No matching field found: getRawRoot for class clojure.lang.Var"
         (try (.-getRawRoot (var inc))
              (catch IllegalArgumentException e (ex-message e))))))

(deftest string-int-needle-is-a-char-search
  ;; c3868: String.indexOf(int) / lastIndexOf(int) search a char (45 is \-)
  (is (= [1 "-b" true]
         ((fn [^String s] [(.indexOf s 45) (.substring s 1 3) (.endsWith s "-c")]) "a-b-c")))
  (is (= 3 (.indexOf "a-b-c" 45 2)))   ; the JVM's answer: the first - at or after index 2 (Clojure 1.12.0)
  (is (= 3 (.lastIndexOf "a-b-c" 45)))
  (is (= -1 (.indexOf "abc" 45))))

(deftest string-index-of-with-from-index
  ;; c6244: the 3-arg dot form answers in chars and honors the from-index, -1 on a miss (the
  ;; clojure.string/index-of nil-on-miss convention is the function form's, not the method's)
  (is (= 5 (.indexOf (str "ab" "cabc") "c" 3)))
  (is (= 2 (.indexOf "abcabc" "c" 0)))
  (is (= -1 (.indexOf "abc" "c" 5)))
  (is (= -1 (.indexOf "abc" "x" 0)))
  (is (= 3 (.indexOf "abc" "" 5)))
  (is (= 2 (.lastIndexOf "abcabc" "c" 4)))   ; the JVM's answer: the last c at or before index 4
  (is (= -1 (.lastIndexOf "abcabc" "c" -1))))

(deftest string-index-of-two-arg-counts-chars
  ;; D69: the 2-arg dot forms count chars, as the 3-arg forms (c6244) and .substring (c6283) do — the
  ;; host leg's byte index (2 for "-") is not Clojure's answer (1)
  (is (= 1 (.indexOf "é-b" "-")))
  (is (= 1 (.lastIndexOf "é-b" "-")))
  (is (= -1 (.indexOf "é-b" "z")))
  (is (= "-b" (.substring "é-b" (.indexOf "é-b" "-")))))

(deftest substring-out-of-range-throws
  ;; c6283: String.substring's bounds are the JVM's — a fault is StringIndexOutOfBoundsException,
  ;; never the JS clamp's shortened string
  (let [sioobe (fn [f] (try (f) :none (catch StringIndexOutOfBoundsException e :sioobe)))]
    (is (= :sioobe (sioobe (fn [] (.substring "abc" 5)))))
    (is (= :sioobe (sioobe (fn [] (.substring "abc" 1 5)))))
    (is (= :sioobe (sioobe (fn [] (.substring "abc" -1 2)))))
    (is (= "bc" (.substring "abc" 1)))
    (is (= "-b" (.substring "a-b-c" 1 3)))))

(deftest nil-string-argument-throws-npe
  ;; c6312: a nil argument to a String method is the JDK's NullPointerException, never a trap
  (let [npe (fn [f] (try (f) :none (catch NullPointerException e :npe)))]
    (is (= [:npe :npe :npe :npe :npe :npe]
           [(npe (fn [] (.indexOf "abc" nil)))
            (npe (fn [] (.lastIndexOf "abc" nil)))
            (npe (fn [] (.startsWith "abc" nil)))
            (npe (fn [] (.endsWith "abc" nil)))
            (npe (fn [] (.replace "abc" nil "x")))
            (npe (fn [] (.replace "abc" "a" nil)))]))))

(defprotocol HasLen (length [x]))
(deftype Sized [] HasLen (length [_] 42))

(deftest protocol-method-by-dot-call
  ;; c6252: a deftype's protocol methods are its class's methods — the reflective (.length x) finds
  ;; the impl the direct (length x) call dispatches to
  (is (= 42 (.length (Sized.))))
  (is (= 42 (length (Sized.)))))

(deftest bare-class-name-constructs
  ;; c5865: a simple class name names the modelled class, as the corpus's oracle resolves it —
  ;; (StringWriter.) builds the java.io.StringWriter the dotted spelling builds
  (let [w (StringWriter.)]
    (spit w "hey")
    (is (= "hey" (.toString w)))))

(deftest print-method-writes-the-reader-form
  ;; c1676 / c1677: print-method over a StringWriter writes the value's reader form
  (let [w (java.io.StringWriter.)]
    (print-method (parse-uuid "b6883c0a-619e-439f-bb6f-251cab91c543") w)
    (is (= "#uuid \"b6883c0a-619e-439f-bb6f-251cab91c543\"" (.toString w))))
  (let [w (java.io.StringWriter.)]
    (print-method #"a+b" w)
    (is (= "#\"a+b\"" (.toString w)))))
