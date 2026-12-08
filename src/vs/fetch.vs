(ns vs.fetch
  "vs.fetch — HTTP requests as Clojure maps, the shape the broker's OAuth exchange and Tigris provisioning name
   (`http/get`, `http/post`, `http/fetch` — atom.broker atom-broker/services/atom-broker/src/broker/auth/oauth.vs,
   provision/bucket.vs), over the vs.host bridge's :fetch family (vs.host/fetch: a frame on the program's stdout, the
   answer on its stdin — the stock wasmtime CLI under vs-term --bridge, Node, a Cloudflare Worker or Durable Object).

     (fetch url opts)   the response {:status n :ok? bool :headers {name value} :body …}
     (get url opts)     fetch with :method \"GET\"
     (post url opts)    fetch with :method \"POST\"

   opts: :method (\"GET\"), :headers {name value}, :body — a string is sent as it is; a map or a vector is sent as its
   JSON text (vs.json) with content-type application/json unless :headers names one — :as :json (the body parsed by
   vs.json/parse-or-nil, keyword keys; nil when it is not JSON) or :as :b64 (the body as base64 text: bytes survive),
   :throw? (default true) — throw ex-info {:status :body} on a status outside 200..299 and on no response; false answers
   them: a status-0 response {:status 0 :ok? false :error why} when no response came.

   request-of and response-of are the two halves around the bridge, pure: what a test checks without a host."
  {:vs/lang true}
  (:refer-clojure :exclude [get])
  (:require [clojure.string :as str]
            [vs.host :as host]
            [vs.json :as json]))

(defn- -has-header? [headers nm]
  (some (fn [k] (= nm (str/lower-case (if (keyword? k) (name k) (str k))))) (keys headers)))

(defn request-of
  "[url init] for vs.host/fetch from fetch's opts"
  [url opts]
  (let [body (clojure.core/get opts :body)
        headers (or (clojure.core/get opts :headers) {})
        json? (or (map? body) (vector? body))
        headers (if (and json? (not (-has-header? headers "content-type")))
                  (assoc headers "content-type" "application/json")
                  headers)]
    [url (cond-> {:method (or (clojure.core/get opts :method) "GET") :headers headers}
           (some? body) (assoc :body (if json? (json/stringify body) body))
           (= :b64 (clojure.core/get opts :as)) (assoc :as :b64))]))

(defn response-of
  "fetch's answer from vs.host/fetch's {:status :headers :body} or {:error why}"
  [url opts r]
  (let [throw? (not (false? (clojure.core/get opts :throw?)))]
    (if (contains? r :error)
      (if throw?
        (throw (ex-info (str "vs.fetch: no response from " url ": " (:error r)) {:url url :status 0 :error (:error r)}))
        {:status 0 :ok? false :headers {} :body nil :error (:error r)})
      (let [st (:status r)
            ok (and (number? st) (>= st 200) (< st 300))
            body (if (= :json (clojure.core/get opts :as)) (json/parse-or-nil (:body r)) (:body r))
            resp {:status st :ok? ok :headers (or (:headers r) {}) :body body}]
        (if (and throw? (not ok))
          (throw (ex-info (str "vs.fetch: " url " answered " st) {:url url :status st :body body}))
          resp)))))

(defn fetch "the response of an HTTP request (opts: the namespace docstring)" [url opts]
  (let [[u init] (request-of url opts)]
    (response-of url opts (host/fetch u init))))

(defn get "fetch with :method GET" [url opts] (fetch url (assoc opts :method "GET")))
(defn post "fetch with :method POST" [url opts] (fetch url (assoc opts :method "POST")))
