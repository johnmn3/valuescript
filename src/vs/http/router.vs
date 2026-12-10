(ns vs.http.router
  "vs.http.router — the data-driven router (phase-s4-web-backend.md §2):

     [[\"/\"         {:get home}]
      [\"/users\"    {:get list-users :post create-user}]
      [\"/users/:id\" {:get show :delete del :parameters {:path {:id :int}}}]
      [\"/static/*path\" {:get serve-static}]
      [\"/api\"       {:middleware [cors json-body]
                     :routes [[\"/v1/items\" {:get list-items}] …]}]]

   Compiled once per `(router routes)`; dispatch walks the compiled
   entries with path-param extraction and coercion (:int / :long,
   :keyword, :uuid); method dispatch inside the matched entry; the
   middleware chain applied outer-most first (reverse of the list), AFTER
   the match: a route's middleware sees the request with its :path-params.
   A parent route's :middleware and path coercions reach every route under
   it (an empty parent path \"\" adds middleware to the routes under it
   without adding a segment).

   Written in-language with no host call — compilation, matching,
   coercion (a decimal parse for :int), the Ring dispatch and reverse
   routing — so it runs on every leg, the wasm leg included. The compiled
   module's `install($, $ns)` registers the vocabulary vs.http.router/router
   · routes->handler · reverse-route.

   SHAPES. A route spec is a map read by `:k` or bare key (:get … :options,
   :middleware, :parameters {:path {…}}, :routes, :name). The handler
   takes a Ring request map and returns the handler's response, or a
   404 / 405 / 400 text/plain response map. Path params ride the request
   as :path-params, a map keyed by keyword (:id), each value the raw path
   segment (not percent-decoded) or its coercion. The handler carries its
   compiled entries as metadata (:vs.http.router/compiled) for
   reverse-route.

   THREAD SAFETY: no module-level mutable state." {:vs/lang true}
  (:require [clojure.string :as str]))

(def ^:private -methods [:get :post :put :delete :patch :head :options])

(defn- -present
  "v, or nil when it is JS-falsy (nil / false / 0 / \"\") — the `||` reads
   route data always had."
  [v]
  (if (or (nil? v) (false? v) (and (number? v) (== v 0)) (= v "")) nil v))

(defn- -rd
  "spec's :k, else its bare \"k\"; nil when absent / falsy or spec is no map."
  [spec k]
  (when (map? spec)
    (or (-present (get spec (keyword k))) (-present (get spec k)))))

(defn- -bare
  "A key as a bare name: a keyword's (its ':' dropped), a string as it is."
  [k]
  (let [s (str k)] (if (str/starts-with? s ":") (subs s 1) s)))

(defn- -parts
  "A path's non-empty segments."
  [path]
  (filterv (fn [p] (not= p "")) (str/split (str path) "/")))

;; ── Compilation ─────────────────────────────────────────────────────────

(defn- -segment [p]
  (cond (str/starts-with? p "*") {:kind :wild :name (subs p 1)}
        (str/starts-with? p ":") {:kind :param :name (subs p 1)}
        :else {:kind :literal :value p}))

(defn- -segments [path] (mapv -segment (-parts path)))

(defn- -handlers
  "The method handlers of a leaf spec, keyed :get … :options (a bare
   \"get\" key wins over :get)."
  [spec]
  (reduce (fn [acc m]
            (let [h (or (-present (get spec (name m))) (-present (get spec m)))]
              (if (some? h) (assoc acc m h) acc)))
          {} -methods))

(defn- -path-coerce
  "(:parameters (:path spec)) merged over the base coerce spec."
  [spec base]
  (let [ps (-rd spec "parameters")
        pc (when (some? ps) (-rd ps "path"))]
    (if (map? pc) (merge base pc) base)))

(defn- -middleware [spec base]
  (let [m (-rd spec "middleware")]
    (if (sequential? m) (into base m) base)))

(defn- compile-routes
  "Compiled entries {:segments :handlers :middleware :coerce :name}, nested
   :routes flattened with their parent's segments, middleware and
   coercions."
  [routes base-mw base-coerce]
  (reduce (fn [acc [path spec]]
            (let [children (-rd spec "routes")]
              (if (some? children)
                (let [prefix (-segments path)]
                  (into acc
                        (map (fn [child] (assoc child :segments (into prefix (:segments child)))))
                        (compile-routes children (-middleware spec base-mw) (-path-coerce spec base-coerce))))
                (conj acc {:segments   (-segments path)
                           :handlers   (-handlers spec)
                           :middleware (-middleware spec base-mw)
                           :coerce     (-path-coerce spec base-coerce)
                           :name       (-rd spec "name")}))))
          [] routes))

;; ── Dispatch ────────────────────────────────────────────────────────────

(defn- -match-segments
  "The path params when pattern matches the path's parts, else nil."
  [pattern parts]
  (let [n  (count pattern)
        np (count parts)]
    (loop [i 0 params {}]
      (if (< i n)
        (let [seg (nth pattern i)]
          (cond (= :wild (:kind seg)) (assoc params (keyword (:name seg)) (str/join "/" (drop i parts)))
                (>= i np) nil
                (and (= :literal (:kind seg)) (not= (:value seg) (nth parts i))) nil
                (= :param (:kind seg)) (recur (inc i) (assoc params (keyword (:name seg)) (nth parts i)))
                :else (recur (inc i) params)))
        (if (= i np) params nil)))))

(defn- -match-route [compiled path]
  (let [parts (-parts path)]
    (some (fn [entry]
            (let [m (-match-segments (:segments entry) parts)]
              (when (some? m) {:entry entry :params m})))
          compiled)))

(defn- -byte [s i] (.charCodeAt s i))   ; a byte: nth reads a UTF-16 char under B1, the loop bounds count bytes

(defn- -digit? [s n j] (and (< j n) (let [b (-byte s j)] (and (>= b 48) (<= b 57)))))

(defn- -parse-int
  "parseInt(v, 10)'s answer: optional leading whitespace and sign, then the
   leading decimal digits; nil when there are none. (Each loop yields an
   index; nil is decided outside them: on the wasm leg a loop whose exit is
   a number or nil returns a stray number for the nil.)"
  [v]
  (let [s     (str v)
        n     (.-length s)   ; bytes, as -byte reads
        start (loop [i 0] (if (and (< i n) (let [b (-byte s i)] (or (= b 32) (and (>= b 9) (<= b 13))))) (recur (inc i)) i))
        sign  (when (< start n) (-byte s start))
        from  (if (or (= sign 45) (= sign 43)) (inc start) start)
        end   (loop [j from] (if (-digit? s n j) (recur (inc j)) j))]
    (when (> end from)
      (let [mag (reduce (fn [acc j] (+ (* acc 10) (- (-byte s j) 48))) 0 (range from end))]
        (if (= sign 45) (- mag) mag)))))

(defn- -uuid?
  "36 characters of hex digits and dashes (^[0-9a-fA-F-]{36}$)."
  [v]
  (let [s (str v)]
    (and (= 36 (.-length s))
         (every? (fn [i] (let [b (-byte s i)]
                           (or (and (>= b 48) (<= b 57)) (and (>= b 97) (<= b 102))
                               (and (>= b 65) (<= b 70)) (= b 45))))
                 (range 36)))))

(defn- -coerce-params
  "{:params coerced :error nil}, or {:error message} at the first param
   that will not coerce (:int / :long, :keyword, :uuid; other types as they
   are)."
  [params coerce]
  (reduce (fn [acc [k t]]
            (let [key (keyword (-bare k))
                  tn  (-bare t)]
              (if (or (some? (:error acc)) (not (contains? (:params acc) key)))
                acc
                (let [v (get (:params acc) key)]
                  (cond (or (= tn "int") (= tn "long"))
                        (let [n (-parse-int v)]
                          (if (nil? n)
                            (assoc acc :error (str "router: cannot coerce " key "=" v " to int"))
                            (assoc-in acc [:params key] n)))
                        (= tn "keyword") (assoc-in acc [:params key] (keyword v))
                        (= tn "uuid") (if (-uuid? v) acc (assoc acc :error (str "router: invalid uuid " v)))
                        :else acc)))))
          {:params params :error nil}
          coerce))

(defn- -text [status body extra-headers]
  {:status  status
   :headers (merge {"content-type" "text/plain"} extra-headers)
   :body    body})

(defn- -assoc-params
  "req + :path-params (a request is a native Ring map on every host)."
  [req params]
  (assoc (or req {}) :path-params params))

(defn- -request-path [req]
  (or (-present (get req :path)) (-present (get req :uri))
      (-present (get req "path")) (-present (get req "uri")) "/"))

(defn- -request-method [req]
  (or (-present (get req :request-method)) (-present (get req "request-method")) :get))

;; ── Router constructor ──────────────────────────────────────────────────

(defn router
  "(router routes) — a Ring handler over the compiled routes; carries the
   compiled entries as its metadata for reverse-route."
  [routes]
  (let [compiled (compile-routes (vec routes) [] {})
        handler
        (fn [req]
          (let [matched (-match-route compiled (-request-path req))]
            (if (nil? matched)
              (-text 404 "Not Found" nil)
              (let [entry    (:entry matched)
                    handlers (:handlers entry)
                    h        (get handlers (-request-method req))]
                (if (nil? h)
                  (-text 405 "Method Not Allowed"
                         {"allow" (str/join ", " (map (fn [m] (str/upper-case (name m)))
                                                      (filter (fn [m] (contains? handlers m)) -methods)))})
                  (let [coerced (-coerce-params (:params matched) (:coerce entry))]
                    (if (some? (:error coerced))
                      (-text 400 (str "Bad Request: " (:error coerced)) nil)
                      (let [wrapped (reduce (fn [w mw] (mw w)) h (reverse (:middleware entry)))]
                        (wrapped (-assoc-params req (:params coerced)))))))))))]
    (with-meta handler {::compiled compiled})))

(def routes->handler router)

(defn reverse-route
  "A URL from a route name and a params map (bare or `:k` keys), over the
   routes vector or a handler router built; nil when the name is unknown."
  ([routes-or-handler name] (reverse-route routes-or-handler name nil))
  ([routes-or-handler name params]
   (let [compiled (if (fn? routes-or-handler)
                    (::compiled (meta routes-or-handler))
                    (compile-routes (vec routes-or-handler) [] {}))
         target   (-bare name)
         entry    (some (fn [e] (when (and (some? (:name e)) (= target (-bare (:name e)))) e)) compiled)
         pv       (fn [n] (let [b (get params n)] (if (nil? b) (get params (keyword n)) b)))]
     (when (some? entry)
       (str "/" (str/join "/" (filter (fn [s] (not= s ""))
                                      (map (fn [seg]
                                             (case (:kind seg)
                                               :literal (:value seg)
                                               :param   (let [v (pv (:name seg))]
                                                          (when (nil? v)
                                                            (throw (ex-info (str "reverseRoute: missing param " (:name seg))
                                                                            {:param (:name seg)})))
                                                          (str v))
                                               (let [v (pv (:name seg))] (if (-present v) (str v) ""))))
                                           (:segments entry)))))))))
