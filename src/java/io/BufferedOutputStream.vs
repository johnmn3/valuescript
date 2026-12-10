(ns java.io.BufferedOutputStream
  "java.io.BufferedOutputStream — bytes held until 8192 (or the size given) wait, then written to the wrapped stream
   (UP1 A6b); a write as large as the buffer goes straight through; flush and close pass the bytes on.
   State: :out :parts :n :size :closed." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.io.OutputStream :as os]))

(defn- flush-buffer [this]
  (let [st (os/-st this) s @st]
    (if (> (get s :n) 0)
      (do (reset! st (assoc s :parts [] :n 0))
          (i/invoke (get s :out) "write" (apply str (get s :parts)))))
    nil))

(i/register-class! "java.io.BufferedOutputStream"
  {:super "java.io.OutputStream" :interfaces []
   :ctor (fn ([out] (i/construct "java.io.BufferedOutputStream" out 8192))
             ([out size]
              (if (<= size 0) (i/throw! "java.lang.IllegalArgumentException" "Buffer size <= 0"))
              (i/new-object "java.io.BufferedOutputStream" {:st (atom {:out out :parts [] :n 0 :size size :closed false})})))
   :methods {"-writeBytes" (fn [this bs]
                             (let [s @(os/-st this)]
                               (cond (>= (.-length bs) (get s :size))
                                       (do (flush-buffer this) (i/invoke (get s :out) "write" bs))
                                     :else
                                       (do (if (> (+ (get s :n) (.-length bs)) (get s :size)) (flush-buffer this))
                                           (swap! (os/-st this) (fn [m] (assoc m :parts (conj (get m :parts) bs)
                                                                               :n (+ (get m :n) (.-length bs)))))))
                               nil))
             "flush"       (fn [this] (flush-buffer this) (i/invoke (get @(os/-st this) :out) "flush"))
             "close"       (fn [this] (let [s @(os/-st this)]
                                        (if (get s :closed) nil
                                          (do (try (flush-buffer this) (i/invoke (get s :out) "flush")
                                                   (finally (swap! (os/-st this) assoc :closed true)
                                                            (i/invoke (get s :out) "close")))
                                              nil))))}})
