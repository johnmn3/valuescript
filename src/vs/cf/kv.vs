(ns vs.cf.kv
  "vs.cf.kv — Cloudflare Workers KV through the host bridge (L18 C10; vs.host's `kv` family): a client over a named KV
   namespace binding of the Worker. Each client function is one blocking op — the wrapper makes the platform call and the
   program is suspended until the answer arrives — so it returns its value, not a Promise.

   Option reading and the result reshaping are written in-language; each KV call is a vs.host op on the binding. The
   namespace's own existence is the host's to answer (a call on an unbound name throws `no kv binding <name>`).

   THE FACADE. `get-text` / `put!` / `delete!` are function calls over a `connect` client, (f client key …), for callers
   written in-language: each reads the client's function by name and calls it as a function value, so a test stands the
   namespace in by a map of functions (\"get\" \"put\" \"delete\").

   SHAPES. `connect` returns a map {\":backend\" \":cf-kv\" \"get\" getJson getWithMetadata put delete list} of functions
   (string keys); opts are read by bare key and by `:k` key; results carry `:k` keys.

   THREAD SAFETY: no module-level mutable state; the binding name lives in the closures `connect` returns." {:vs/lang true}
  (:require [vs.host :as host]
            [vs.cljs.json :as json]))

(defn- -opt
  "opts' bare \"k\", else its :k, else `default`"
  [opts k default]
  (let [v (when (map? opts) (get opts k))
        v (if (nil? v) (when (map? opts) (get opts (keyword k))) v)]
    (if (nil? v) default v)))

(defn- -put-opts [opts]
  (let [ttl      (-opt opts "expirationTtl" (-opt opts "expiration-ttl" nil))
        expiry   (-opt opts "expiration" nil)
        metadata (-opt opts "metadata" nil)]
    (cond-> {}
      ttl      (assoc "expirationTtl" ttl)
      expiry   (assoc "expiration" expiry)
      metadata (assoc "metadata" metadata))))

;; `list`'s page. A KV binding answers a page ({keys list_complete cursor}): used as it is. An object's own storage
;; (ctx.storage.kv) has no pages and the host answers its whole listing ({keys} only, in its own order): the page is
;; cut HERE — names in order, those after `cursor` (the last name of the previous page), at most `limit`, complete when
;; nothing is left after them, the cursor the page's last name when something is.
(defn page
  "(vs.cf.kv/page answer limit cursor) — the page `list` returns from the host's `answer` (public so a test can stand a host
   answer in)"
  [r limit cursor]
  (if (contains? r "list_complete")
    r
    (let [names (vec (sort (map (fn [k] (get k "name")) (get r "keys"))))
          more  (if (or (nil? cursor) (= cursor ""))
                  names
                  (vec (drop-while (fn [n] (<= (compare n cursor) 0)) names)))
          page  (if limit (vec (take limit more)) more)
          done  (= (count page) (count more))]
      {"keys" (mapv (fn [n] {"name" n}) page)
       "list_complete" done
       "cursor" (if done nil (peek page))})))

(defn connect
  "(vs.cf.kv/connect env binding-name) — a KV client over the named binding (its functions block; the binding is the
   host's, so a missing one throws at the first call)"
  [_env binding-name]
  {":backend" ":cf-kv"
   "get" (fn [key opts]
           (let [t (host/kv-get binding-name key)]
             (if (= "json" (-opt opts "type" "text")) (when t (json/read-str t)) t)))
   "getJson" (fn [key] (let [t (host/kv-get binding-name key)] (when t (json/read-str t))))
   "getWithMetadata" (fn [key]
                       (let [r (host/kv-get-with-metadata binding-name key)]
                         {":value" (get r "value") ":metadata" (get r "metadata")}))
   "put" (fn [key value opts]
           (host/kv-put-opts binding-name key
                             (if (or (map? value) (vector? value) (seq? value)) (json/write-str value) (str value))
                             (-put-opts opts))
           nil)
   "delete" (fn [key] (host/kv-delete binding-name key) nil)
   "list" (fn [opts]
            (let [limit  (-opt opts "limit" nil)
                  cursor (-opt opts "cursor" nil)
                  r (page (host/kv-list-page binding-name (-opt opts "prefix" "") limit cursor) limit cursor)
                  c (get r "cursor")]
              {":keys" (mapv (fn [k] {":name" (get k "name") ":metadata" (get k "metadata")}) (get r "keys"))
               ":list-complete" (get r "list_complete")
               ":cursor" (if (or (nil? c) (= c "")) nil c)}))})

;; ── Facade — function calls over a connect client ───────────────────────

(defn get-text
  "(vs.cf.kv/get-text client key) — key's value as text; nil when the key is absent."
  [client key]
  ((get client "get") key nil))

(defn put!
  "(vs.cf.kv/put! client key value opts) — writes value (a string; a map or vector is JSON-written) under key; opts as
   the client's put reads them ({:expirationTtl s}, expiration, metadata)."
  [client key value opts]
  ((get client "put") key value opts))

(defn delete!
  "(vs.cf.kv/delete! client key) — removes key."
  [client key]
  ((get client "delete") key))
