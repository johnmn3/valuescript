(ns vs.http
  "vs.http — the HTTP client, the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1, row L9):
     (request req) (request-all reqs) platform   eve.http: eve's request map {:method :url :headers :body :body-as},
                                                 its answer {:status :headers :body} — the same call on every eve host
     (fetch url [init]) (get url [init]) (post url body [init])
                                                 what vs.fetch offered: {:status :headers :body}, or {:error why} when no
                                                 response came; init {:method :headers :body :as :b64}
   Both over the host bridge's fetch family: eve.http through its VS adapter, the rest through vs.base.http. A program
   names this namespace (js/fetch is vs.http/fetch), never vs.base.http or eve.http. (Was vs.fetch.)"
  (:refer-clojure :exclude [get])
  (:require [vs.base.http :as b]
            [eve.http :as e]))

(def request e/request)
(def request-all e/request-all)
(def platform e/platform)
(defn fetch ([url] (b/fetch url)) ([url init] (b/fetch url init)))
(defn get ([url] (b/get url)) ([url init] (b/get url init)))
(defn post ([url body] (b/post url body)) ([url body init] (b/post url body init)))
