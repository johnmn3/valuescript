;; work: L15 host-interop · constraint: C15
;; VSv1 citation: vs.http.router (1b37d45e:src/vs/stdlib/http/router.js) -- route table in, Ring handler out; a miss is
;; 404, a wrong method 405 (vs/src/vs/http/router.vs docstring).
(ns hi-router-test
  "L15 C15: vs.http.router dispatches a Ring request map hostlessly."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.http.router :as r]))

(deftest hi-c15-router-dispatches-hostlessly
  (let [h (r/router [["/hello" {:get (fn [req] {:status 200 :body "hi"})}]
                     ["/users/:id" {:get (fn [req] {:status 200 :body (get-in req [:path-params :id])})}]])]
    (is (= {:status 200 :body "hi"} (h {:request-method :get :uri "/hello" :headers {} :body nil})))
    (is (= "7" (:body (h {:request-method :get :uri "/users/7" :headers {} :body nil}))))
    (is (= 404 (:status (h {:request-method :get :uri "/nope" :headers {} :body nil}))))
    (is (= 405 (:status (h {:request-method :post :uri "/hello" :headers {} :body nil}))))))
