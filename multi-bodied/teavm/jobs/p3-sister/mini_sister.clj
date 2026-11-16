;; Lane L miniature: cohost.teavm-sister on a plain JVM (the service
;; logic seat — gate, registry, Reflector route) before any wasm
;; build. Run: java -cp <clojure.jar:spec:core.specs:vendor:src>
;; clojure.main mini_sister.clj — DONE line or failure.
(require 'cohost.teavm-sister)
(def svc (resolve 'cohost.teavm-sister/invoke-member))
(def in-set? (resolve 'cohost.teavm-sister/in-invoke-set?))
(def fails (atom 0))
(defn check [label expected actual]
  (if (= expected actual)
    (println "OK  " label "=" (pr-str actual))
    (do (swap! fails inc)
        (println "FAIL" label "expected" (pr-str expected) "got" (pr-str actual)))))
(defn check-match [label re actual]
  (if (and (string? actual) (re-find re actual))
    (println "OK  " label "~" (str re))
    (do (swap! fails inc)
        (println "FAIL" label "expected match" (str re) "got" (pr-str actual)))))
(defn refusal-token [label token f]
  (check-match label (re-pattern token)
               (try (f) "NO-THROW"
                    (catch clojure.lang.ExceptionInfo e (ex-message e))
                    (catch Throwable e (str "WRONG-CLASS " (type e) " " (ex-message e))))))

;; gate truth-table spot checks
(check "set ArrayList" true (in-set? "java.util.ArrayList"))
(check "set String" true (in-set? "java.lang.String"))
(check "set PersistentVector" true (in-set? "clojure.lang.PersistentVector"))
(check "set PV$Node" true (in-set? "clojure.lang.PersistentVector$Node"))
(check "set stream OUT" false (in-set? "java.util.stream.Stream"))
(check "set nio.file OUT" false (in-set? "java.nio.file.Path"))
(check "set clojure.lang.RT OUT" false (in-set? "clojure.lang.RT"))
(check "set swing OUT" false (in-set? "javax.swing.JFrame"))

;; census
(let [c (svc {:op :census})]
  (check "census packages" 17 (:package-count c))
  (check "census classes" 28 (:class-count c)))

;; construct + invoke round trip (SIS-2 shape)
(def al (svc {:op :construct :class "java.util.ArrayList" :args []}))
(check "ArrayList class" "java.util.ArrayList" (:class al))
(check "ArrayList handle?" true (string? (:cohost/handle al)))
(check "add alpha" true (svc {:op :invoke :receiver al :member "add" :args ["alpha"]}))
(check "add beta" true (svc {:op :invoke :receiver al :member "add" :args ["beta"]}))
(check "size" 2 (svc {:op :invoke :receiver al :member "size" :args []}))
(check "get 0" "alpha" (svc {:op :invoke :receiver al :member "get" :args [0]}))

;; stateful object: two invokes mutate, third reads (SIS-2 miniature)
(def sb (svc {:op :construct :class "java.lang.StringBuilder" :args ["ab"]}))
(def sb2 (svc {:op :invoke :receiver sb :member "append" :args ["cd"]}))
(check "append returns live" "java.lang.StringBuilder" (:class sb2))
(check "sb toString" "abcd" (svc {:op :invoke :receiver sb :member "toString" :args []}))

;; statics + fields
(check "Math/max" 7 (svc {:op :static :class "java.lang.Math" :member "max" :args [7 3]}))
(def uuid (svc {:op :static :class "java.util.UUID" :member "randomUUID" :args []}))
(check "UUID class" "java.util.UUID" (:class uuid))
(check-match "UUID string" #"^[0-9a-f-]{36}$"
             (svc {:op :invoke :receiver uuid :member "toString" :args []}))
(check "Thread/MAX_PRIORITY" 10
       (svc {:op :field-get :class "java.lang.Thread" :member "MAX_PRIORITY" :static true}))
(def zero (svc {:op :field-get :class "java.math.BigInteger" :member "ZERO" :static true}))
(check "BigInteger.ZERO is data" true (== 0 zero))
(def loc (svc {:op :field-get :class "java.util.Locale" :member "ENGLISH" :static true}))
(check "Locale.ENGLISH class" "java.util.Locale" (:class loc))
(check "Locale language" "en"
       (svc {:op :invoke :receiver loc :member "getLanguage" :args []}))
(def ioe (svc {:op :construct :class "java.io.InterruptedIOException" :args []}))
(svc {:op :field-set :receiver ioe :member "bytesTransferred" :args [41]})
(check "field-set/get" 41 (svc {:op :field-get :receiver ioe :member "bytesTransferred"}))

;; throwing member propagates the real exception
(check-match "get 99 throws" #"IndexOutOfBoundsException"
             (try (svc {:op :invoke :receiver al :member "get" :args [99]}) "NO-THROW"
                  (catch Throwable e (str (type e)))))

;; named refusals outside the set
(refusal-token "refuse stream" "cohost.teavm-sister/out-of-set.*java.util.stream.Collectors"
               #(svc {:op :static :class "java.util.stream.Collectors" :member "toList" :args []}))
(refusal-token "refuse swing" "cohost.teavm-sister/out-of-set.*javax.swing.JFrame"
               #(svc {:op :construct :class "javax.swing.JFrame" :args []}))
(refusal-token "refuse nio" "cohost.teavm-sister/out-of-set.*java.nio.file.Paths"
               #(svc {:op :static :class "java.nio.file.Paths" :member "get" :args ["x"]}))

;; unconvertible argument (a shim-instance map is data, not the object)
(refusal-token "unconvertible" "cohost.teavm-sister/unconvertible-argument"
               #(svc {:op :invoke :receiver al :member "add" :args [{:vs-type "java.io.File" :path "/x"}]}))

;; v2 matcher narrowing: loud refusals, never approximations.
;; append(CharSequence) is a subtype-congruence fit the name-based
;; matcher does not make; append(Object) IS an exact fit, so a
;; StringBuilder argument resolves there (its string form is
;; appended — the honest Java answer at this matcher's precision).
(def sbq (svc {:op :construct :class "java.lang.StringBuilder" :args ["q"]}))
(check "append SB-arg via Object" "java.lang.StringBuilder"
       (:class (svc {:op :invoke :receiver sb :member "append" :args [sbq]})))
(check "sb after Object append" "abcdq"
       (svc {:op :invoke :receiver sb :member "toString" :args []}))
;; a member with no name-fit at all refuses by name.
(refusal-token "max String-arg" "cohost.teavm-sister/no-applicable-method"
               #(svc {:op :static :class "java.lang.Math" :member "max" :args ["x" 1]}))
;; String.format is varargs-only.
(refusal-token "varargs-only member" "cohost.teavm-sister/no-applicable-method"
               #(svc {:op :static :class "java.lang.String" :member "format" :args ["%d" 1]}))

;; release, then stale handle is loud
(check "release sb" {:released (:cohost/handle sb)} (svc {:op :release :receiver sb}))
(refusal-token "stale handle" "cohost.teavm-sister/stale-handle"
               #(svc {:op :invoke :receiver sb :member "toString" :args []}))

(println (if (zero? @fails) "MINI-SISTER DONE" (str "MINI-SISTER FAILS=" @fails)))
(System/exit (if (zero? @fails) 0 1))
