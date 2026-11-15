(ns java.io.BufferedWriter
  "java.io.BufferedWriter — characters held until 8192 (or the size given) wait, then written to the wrapped writer
   (UP1 A6b); flush and close pass them on, newLine writes \\n. State: :out :parts :n :sz :closed." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.Reader :as r]
            [java.io.Writer :as w]))

(defn- flush-buffer [this]
  (let [st (w/-st this) s @st]
    (if (> (get s :n) 0)
      (do (reset! st (assoc s :parts [] :n 0))
          (i/invoke (get s :out) "write" (apply str (get s :parts)))))
    nil))

(defn- state [out sz]
  (if (<= sz 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
  (if (nil? out) (i/throw! "java.lang.NullPointerException" nil))
  {:out out :parts [] :n 0 :sz sz :closed false})

(i/register-class! "java.io.BufferedWriter"
  {:super "java.io.Writer" :interfaces []
   :ctor (fn ([out] (i/new-object "java.io.BufferedWriter" {:st (atom (state out 8192))}))
             ([out sz] (i/new-object "java.io.BufferedWriter" {:st (atom (state out sz))})))
   :methods {"-writeStr" (fn [this s]
                           (let [st (w/-st this) m @st]
                             (if (get m :closed) (r/-closed!))
                             (reset! st (assoc m :parts (conj (get m :parts) s) :n (+ (get m :n) (count s))))
                             (if (>= (+ (get m :n) (count s)) (get m :sz)) (flush-buffer this))
                             nil))
             "newLine"   (fn [this] (w/-write-str this "\n"))
             "flush"     (fn [this]
                           (if (get @(w/-st this) :closed) (r/-closed!))
                           (flush-buffer this)
                           (i/invoke (get @(w/-st this) :out) "flush"))
             "close"     (fn [this]
                           (let [m @(w/-st this)]
                             (if (get m :closed)
                               nil
                               (do (flush-buffer this)
                                   (swap! (w/-st this) assoc :closed true)
                                   (i/invoke (get m :out) "close")
                                   nil))))}})
