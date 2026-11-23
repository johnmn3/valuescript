;; GENERATED from vs/test/eve-kernel/throwables.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.throwables
    "KE-1's throwables cases — test code, not eve's (the host exceptions eve's resident code raises (KE-0 §10.1.4's throwable row: a JDK class's raise, case's no-match, assert) and an ex-info): each case of vs/test/eve-kernel/throwables.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value.")

(def cases
     [(fn [] (case 3 1 :a 2 :b))
      (fn [] (throw (UnsupportedOperationException.)))
      (fn [] (throw (IllegalArgumentException. "bad arg")))
      (fn [] (throw (RuntimeException. (str "Key already present: " :k))))
      (fn [] (throw (ex-info "boom" {:a 1})))
      (fn [] (assert (= 1 2) "nope"))
      (fn [] (throw (IllegalStateException. (pr-str [1 "x"]))))])

(defn run [i] ((nth cases i)))
