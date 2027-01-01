(ns js-weakmap-test
    "js.WeakMap (vs/src/js/WeakMap.vs) — JavaScript's WeakMap as replicant.dom (replicant 2026.07.1) uses it for a rendered
   node's life-cycle memory: (def memories (js/WeakMap.)), (.set memories node memory), (.get memories node). Keys are
   objects: a DOM node's handle names its node, a box is itself; a primitive key is JavaScript's TypeError."
    (:require [clojure.test :refer [deftest is]]
              [vs.dom :as dom]))

(dom/headless!)   ; the nodes used as keys are the headless document's: a program with no page has no other

(deftest get-set-has-delete
         (let [m (js/WeakMap.)
               a (.createElement js/document "div")
               b (.createElement js/document "div")
               o #js {:k 1}]
              (is (identical? m (.set m a 1)))                       ; set answers the map
              (.set m o :box)
              (is (= 1 (.get m a)))
              (is (= 1 (.get m (.-lastChild (doto (.createElement js/document "p") (.appendChild a))))))   ; the same node, read back
              (is (nil? (.get m b)))
              (is (= :box (.get m o)))
              (is (.has m a))
              (is (not (.has m b)))
              (is (true? (.delete m a)))
              (is (false? (.delete m a)))
              (is (not (.has m a)))))

(deftest keys-are-objects
         (let [m (js/WeakMap.)]
              (is (= "Invalid value used as weak map key"
                     (try (.set m "s" 1) nil (catch :default e (.-message e)))))
              (is (= "Invalid value used as weak map key"
                     (try (.set m 42 1) nil (catch :default e (.-message e)))))
              (is (instance? js/WeakMap m))))

(deftest initial-entries
         (let [k (.createElement js/document "span")
               m (js/WeakMap. [[k "v"]])]
              (is (= "v" (.get m k)))))
