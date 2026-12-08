(ns vs.cf.d1
  "vs.cf.d1 — Cloudflare D1 through the host bridge (GAPS H3; vs.host's `d1` family): a client over a D1 database
   binding of the Worker or Durable Object. Each call is ONE blocking op on the binding — the wrapper makes the platform
   call (src/hosts/cloudflare/wasi.mjs `bindingOps` d1) and the program is suspended until the answer arrives — so each
   returns its value, not a Promise.

   THE OPS (the host's verbs; a statement is its SQL and a vector of parameters, each a number, string, boolean or nil):
     exec  binding sql params  -> {results [row …] changes n last_row_id id}   prepare(sql).bind(…params).all()
     first binding sql params  -> the first row, or nil                       prepare(sql).bind(…params).first()
     batch binding [[sql params] …] -> one exec answer a statement, in order, as ONE transaction (DB.batch)
   A binding the host does not hold fails the call: `no d1 binding <name>`.

   THE FACADE (vs.sql's shape, which the broker's account plane calls): `connect` names the binding; `execute`,
   `query`, `query-one` and `batch` take the client first. A row is a map keyed by its columns' names as D1 spells them
   (:domain_id — never re-spelt), every selected column present, NULL as nil; a BLOB column's value is a vector of its
   bytes. `execute` answers {:changes n :last-id id}; `query` a vector of rows ([] for none); `query-one` the first row
   or nil; `batch` a vector of {:rows [row …] :changes n :last-id id}, one a statement.

   THREAD SAFETY: no module-level mutable state; the binding name lives in the client map `connect` returns."
  {:vs/lang true}
  (:require [vs.host :as host]))

(defn connect
  "(vs.cf.d1/connect env) / (connect env binding-name) — a client over the D1 binding (default \"DB\"). The binding is
   the host's, so a missing one fails at the first call, not here."
  ([env] (connect env "DB"))
  ([_env binding-name] {:vs.cf.d1/binding (str binding-name)}))

(defn- -binding [db]
  (cond (string? db) db
        (map? db) (or (get db :vs.cf.d1/binding)
                      (throw (ex-info "vs.cf.d1: not a D1 client (connect answers one)" {:client db})))
        :else (throw (ex-info "vs.cf.d1: not a D1 client (connect answers one)" {:client db}))))

(defn- -params [params] (vec (or params [])))

(defn- -row
  "a host row {\"column\" value} as a map keyed by the column's keyword; nil stays nil"
  [r]
  (when (map? r)
    (reduce (fn [acc k] (assoc acc (keyword k) (get r k))) {} (keys r))))

(defn- -result [r]
  {:rows (mapv -row (or (get r "results") []))
   :changes (or (get r "changes") 0)
   :last-id (get r "last_row_id")})

;; ── the host's verbs ─────────────────────────────────────────────────────────────────────────────────────────────
(defn exec
  "runs one statement: {:rows [row …] :changes n :last-id id}"
  ([db sql] (exec db sql []))
  ([db sql params] (-result (host/value! [:d1 :exec (-binding db) sql (-params params)]))))

(defn first-row
  "runs one statement: its first row, or nil"
  ([db sql] (first-row db sql []))
  ([db sql params] (-row (host/value! [:d1 :first (-binding db) sql (-params params)]))))

(defn batch
  "runs the statements [[sql params] …] as one transaction: a vector of {:rows :changes :last-id}, one a statement"
  [db stmts]
  (mapv -result (host/value! [:d1 :batch (-binding db)
                              (mapv (fn [[sql params]] [sql (-params params)]) stmts)])))

;; ── vs.sql's facade ──────────────────────────────────────────────────────────────────────────────────────────────
(defn execute
  "a statement that writes: {:changes n :last-id id}"
  ([db sql] (execute db sql []))
  ([db sql params] (dissoc (exec db sql params) :rows)))

(defn query
  "a statement that reads: a vector of rows ([] for none)"
  ([db sql] (query db sql []))
  ([db sql params] (:rows (exec db sql params))))

(defn query-one
  "a statement that reads one row: the first, or nil"
  ([db sql] (query-one db sql []))
  ([db sql params] (first-row db sql params)))
