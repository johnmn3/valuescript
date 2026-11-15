(ns try-finally-test
  (:require [clojure.test :refer [deftest is testing]]))

;; core.vs prog--try-runtime: a try's finally runs on every way out a program exception takes — after the body, after
;; the handler, and before an exception leaves (no handler, or the handler's own throw). MEASURED before (a3bf1a9e):
;; leaving by an exception skipped it, so `(try (throw …) (finally (reset! g 1)))` left g 0 and a `binding` whose
;; body threw kept its frame pushed (vs/repl/OUTPUT-CONTROL.md §10).

(defn leaves-by-a-throw [log] (try (throw (ex-info "x" {})) (finally (swap! log conj :fn))))

(deftest finally-runs-on-every-way-out
  (let [log (atom [])]
    (is (= :out (try (try (throw (ex-info "a" {})) (finally (swap! log conj :a))) (catch :default e :out)))
        "no handler: the finally runs, then the exception leaves")
    (is (= :caught (try (throw (ex-info "b" {})) (catch :default e :caught) (finally (swap! log conj :b)))))
    (is (= "c2" (try (try (throw (ex-info "c" {})) (catch :default e (throw (ex-info "c2" {}))) (finally (swap! log conj :c)))
                     (catch :default e (ex-message e))))
        "the handler's own throw: the finally runs, then that exception leaves")
    (is (= 1 (try 1 (finally (swap! log conj :d)))))
    (is (= :out (try (leaves-by-a-throw log) (catch :default e :out))) "inside a defn")
    (is (= [:a :b :c :d :fn] @log) "each finally ran once, in order")))

(def ^:dynamic *depth* 0)

(deftest a-binding-whose-body-throws-pops-its-frame
  (is (= :out (try (binding [*depth* 5] (throw (ex-info "inside" {}))) (catch :default e :out))))
  (is (= 0 *depth*) "the binding's finally restored the root value"))

;; U7 (model-migration D2-37 unit 3a): binding's push is OUTSIDE its try (macros.vs binding-core, Clojure's shape). A push
;; that throws — an init that throws, a var no ^:dynamic def made bindable (bcheck's refusal) — opened no frame, so no
;; finally pops one. MEASURED before (the shipped pair 690665cd): under an outer (binding [*depth* 1] …) both read *depth*
;; as 0 after the throw — the inner finally popped the ENCLOSING frame.
(def ^:dynamic *inner* 0)
(def not-dynamic 5)

(deftest a-binding-whose-push-throws-pops-nothing
  (binding [*depth* 1]
    (is (= :out (try (binding [*inner* 2] (throw (ex-info "body" {}))) (catch :default e :out))))
    (is (= 1 *depth*) "a throwing body: its own frame popped, the enclosing one kept")
    (is (= :out (try (binding [*inner* (throw (ex-info "init" {}))] :never) (catch :default e :out))))
    (is (= 1 *depth*) "a throwing init: no frame opened, the enclosing one kept")
    (is (= :out (try (binding [not-dynamic 7] :never) (catch :default e :out))))
    (is (= 1 *depth*) "a refused non-dynamic var: no frame opened, the enclosing one kept"))
  (is (= 0 *depth*) "the outer binding's own finally restored the root"))
