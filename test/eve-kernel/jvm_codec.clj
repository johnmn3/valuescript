;; jvm_codec.clj — the JVM's answers for kernel_codec.py: eve.net.codec/encode on eve's reference host, one line a case of
;; codec.cases (an EDN value a line): `<case> => <root key hex> <block count>`, or `<case> => UNENCODABLE` where the codec
;; refuses the value (its ex-info of :type :unencodable) — with the argument `messages`, `<case> => UNENCODABLE <its
;; ex-message>` (the KE-1 case sets: the kernel's thrown ex-info read back, its message compared too), any other throw as
;; `THROWN <its class>: <its message>`; with `run <ns>`, the same for a thunk set, case i's value (<ns>/run i) — the lazy
;; set (eve-kernel-test.lazy, the default) and KE-0's (eve-kernel-test.numbers, .preds, .strings, .arrays, .colls,
;; .throwables: vs/test/eve-kernel/gen-probes):
;;   cd eve && clojure -Sdeps '{:aliases {:ke1 {:extra-paths ["../vs/test-kernels/codec/cljc"]}}}' -M:ke1 \
;;            ../vs/test/eve-kernel/jvm_codec.clj run < ../vs/test/eve-kernel/lazy.cases > ../vs/test/eve-kernel/lazy.expected
;;
;;   cd eve && clojure -M ../vs/test/eve-kernel/jvm_codec.clj < ../vs/test/eve-kernel/codec.cases \
;;            > ../vs/test/eve-kernel/codec.expected
;; Standalone script (run alone: clojure -M <this file>). The duplicate-require and
;; redefined-var ignores below cover an analyzer artifact: the test/eve-kernel scripts
;; are ns-less and analyzed as one shared user namespace, so this file's own require
;; and its `out` def read as duplicates/redefinitions of its sibling scripts'. This
;; require and this def are this file's own (the analyzer's visit order decides which
;; sibling reads as the original, so every sibling carries the ignores).
#_{:clj-kondo/ignore [:duplicate-require]}
(require '[eve.net.codec :as c] '[clojure.edn :as edn] '[clojure.string :as str])
;; the cases are UTF-8 text whatever the platform's encoding: read and written as such
#_{:clj-kondo/ignore [:redefined-var]}
(def out (java.io.PrintStream. (java.io.FileOutputStream. java.io.FileDescriptor/out) true "UTF-8"))
;; a message on one line: its newlines written \n (assert's message holds the form on a second line)
(defn esc [m] (when m (str/replace m "\n" "\\n")))
(def messages? (contains? #{"messages" "run"} (first *command-line-args*)))
;; `run`: case i's value is (eve-kernel-test.lazy/run i) — the lazy set's thunks (vs/test-kernels/codec/cljc on the path)
(def run (when (= "run" (first *command-line-args*))
               (let [n (symbol (or (second *command-line-args*) "eve-kernel-test.lazy"))] (require n) (resolve (symbol (name n) "run")))))
;; splint/disable reason: the catch in this loop must see every throwable a case can
;; raise — classifying throws (UNENCODABLE vs THROWN vs rethrow) is the script's
;; contract, and every input line must produce exactly one answer line.
#_{:splint/disable [lint/catch-throwable]}
(doseq [[i line] (map-indexed vector (remove str/blank? (line-seq (java.io.BufferedReader. (java.io.InputStreamReader. System/in "UTF-8")))))]
       (.println out (str line " => "
                          (try (let [r (c/encode (if run (run i) (edn/read-string line)))] (str (:root r) " " (count (:blocks r))))
                               (catch Throwable e
                                      (cond (= :unencodable (:type (ex-data e)))
                                            (if messages? (str "UNENCODABLE " (esc (ex-message e))) "UNENCODABLE")
                                  ;; any other throw: its class and message (the throwables set: a JDK class's raise, an ex-info)
                                            messages? (str "THROWN " (.getName (class e)) ": " (esc (ex-message e)))
                                            :else (throw e)))))))
