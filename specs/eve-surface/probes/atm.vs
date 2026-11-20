;; atm: at.vs plus one defmacro — the eve-macro program route (THE SESSION with eve installed), measured against at.vs.
;; S3 (specs/eve-surface/IMPL-PLAN.md): vs.core's atom against eve.atom's — the operations vs.core's facade would route,
;; each in its own try, on a native atom and an eve in-process atom; then a timed swap! loop on each. On the JVM every
;; AT row reads the same on both sides (eve's MmapAtom implements IDeref, IAtom, IRef). Runs through THE SESSION.
(ns at.main (:require [eve.atom :as ea] [eve.core :as ec]))
(defmacro twice [x] `(do ~x ~x))
(defn tm [label n f] (let [a (System/nanoTime) r (f) b (System/nanoTime)] (println "AT-TIME" label n (quot (- b a) 1000) "us") r))
(defn run [f] (try [:ok (f)] (catch Throwable e [:throw (.getMessage e)])))
(def a (atom 0))
(def e (run #(ea/atom 0)))
(println "AT-MAKE" (pr-str (first e)) (if (= :ok (first e)) (str (type (second e))) (second e)))
(def e (second e))
(def rows
  [["deref"            #(deref a)                            #(deref e)]
   ["eve.core/-deref"  #(ec/-deref a)                        #(ec/-deref e)]
   ["swap!"            #(swap! a inc)                        #(swap! e inc)]
   ["swap!-args"       #(swap! a + 2 3)                      #(swap! e + 2 3)]
   ["eve.core/-swap!"  #(ec/-swap! a inc)                    #(ec/-swap! e inc)]
   ["reset!"           #(reset! a 10)                        #(reset! e 10)]
   ["eve.core/-reset!" #(ec/-reset! a 11)                    #(ec/-reset! e 11)]
   ["cas-hit"          #(compare-and-set! a 11 12)           #(compare-and-set! e 11 12)]
   ["cas-miss"         #(compare-and-set! a 99 13)           #(compare-and-set! e 99 13)]
   ["swap-vals!"       #(swap-vals! a inc)                   #(swap-vals! e inc)]
   ["reset-vals!"      #(reset-vals! a 20)                   #(reset-vals! e 20)]
   ["watch"            #(let [s (atom [])] (add-watch a :w (fn [_ _ o n] (swap! s conj [o n]))) (swap! a inc) (remove-watch a :w) @s)
                       #(let [s (atom [])] (add-watch e :w (fn [_ _ o n] (swap! s conj [o n]))) (swap! e inc) (remove-watch e :w) @s)]
   ["validator"        #(do (set-validator! a number?) (run (fn [] (reset! a :x))))
                       #(do (set-validator! e number?) (run (fn [] (reset! e :x))))]
   ["map-value"        #(do (reset! a {:k [1 2]}) (swap! a update-in [:k] conj 3))
                       #(do (reset! e {:k [1 2]}) (swap! e update-in [:k] conj 3))]
   ["deref-after"      #(deref a)                            #(deref e)]])
(doseq [[nm native eve] rows]
  (let [x (run native) g (run eve)]
    (println (if (= g x) "AT-OK " "AT-BAD") nm (if (= g x) (pr-str x) (str "eve " (pr-str g) " native " (pr-str x))))))
;; the swap! loop on each side, through whichever spelling the rows show works on eve (swap!, else eve.core/-swap!)
(def n 2000)
(reset! a 0)
(tm "native swap!" n #(loop [i 0] (when (< i n) (swap! a inc) (recur (inc i)))))
(let [via (cond (= :ok (first (run #(swap! e identity)))) "swap!"
                (= :ok (first (run #(ec/-swap! e identity)))) "eve.core/-swap!"
                :else nil)]
  (if (nil? via)
    (println "AT-TIME eve none: no swap spelling answers on an eve atom")
    (do (run #(ec/-reset! e 0)) (run #(reset! e 0))
        (tm (str "eve " via) n (if (= via "swap!")
                                  #(loop [i 0] (when (< i n) (swap! e inc) (recur (inc i))))
                                  #(loop [i 0] (when (< i n) (ec/-swap! e inc) (recur (inc i))))))
        (println "AT-FINAL native" @a "eve" (run #(deref e)) (run #(ec/-deref e))))))
