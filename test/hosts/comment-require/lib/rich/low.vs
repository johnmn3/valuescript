(ns rich.low)

(defn h [x] [:h x])

(comment
  (require '[rich.top :as top] '[rich.sum :as sum])
  (top/all)
  (sum/ten))
