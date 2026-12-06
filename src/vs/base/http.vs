(ns vs.base.http
  "vs.base.http — the HTTP client (the base, was vs.fetch; a program names vs.http, the facade over eve.http that keeps
   these names: John's layering, INSPECT-SIMULATOR-PLAN U1 L9) — (L15 C25, gap G7; VSv1's vs.fetch, 1b37d45e:src/vs/stdlib/fetch.js) over the host
   bridge's fetch family (vs.host, L18 C1). A program's request is one `fetch` op; the host makes the platform call
   (Node's fetch, the Python host's urllib, a Worker's fetch) and answers the response. The call blocks until it is
   answered — no Promise: the host suspends or waits.

   (fetch url)            {:status 200 :headers {\"content-type\" …} :body \"…\"}, or {:error why} when no response
   (fetch url init)       init {:method \"POST\" :headers {…} :body \"…\" :as :b64} — :as :b64 answers the body as base64
   (get url) (get url init)                 a GET
   (post url body) (post url body init)     a POST of `body` (UTF-8 text)

   Where no host serves the family (the stock wasmtime CLI, `vs test`) every call throws `no host serves op family
   :fetch` — loudly, by name (vs/docs/architecture.md §Host capabilities)." {:vs/lang true}
  (:refer-clojure :exclude [get])
  (:require [vs.host :as host]))

(defn fetch
  "the response of an HTTP request to `url`: {:status n :headers {name value} :body text}, or {:error why}"
  ([url] (host/fetch url {}))
  ([url init] (host/fetch url init)))

(defn get
  "a GET of `url`: fetch's answer"
  ([url] (fetch url {:method "GET"}))
  ([url init] (fetch url (assoc init :method "GET"))))

(defn post
  "a POST of `body` to `url`: fetch's answer"
  ([url body] (fetch url {:method "POST" :body body}))
  ([url body init] (fetch url (assoc init :method "POST" :body body))))
