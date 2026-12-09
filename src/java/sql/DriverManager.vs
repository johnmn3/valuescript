(ns java.sql.DriverManager
  "java.sql.DriverManager — JDBC over the host's SQL family (K6: next.jdbc in usermanager-example). One database a host:
   a jdbc URL names it to the program, the host decides which file it is (vs.host's sql family: VS_HOST_SQL on the
   native host, in memory when unset). getConnection answers a connection whose statements run through
   vs.host/sql-exec; a result set's columns, in order and with their tables, come from vs.host/sql-meta
   (ResultSetMetaData.getTableName, which next.jdbc qualifies its keys by). Transactions are the database's own
   statements (BEGIN / COMMIT / ROLLBACK); an update count is SQLite's changes(), a generated key last_insert_rowid()
   (sqlite-jdbc's column label). Labeled distances: values are the host's storage classes (INTEGER and REAL a number,
   TEXT a string, BLOB its base64 text); a column's declared type is java.sql.Types/OTHER." {:vs/lang true}
  (:require [vs.interop :as i]
            [vs.host :as host]
            [clojure.string :as s]
            [java.sql.SQLException]
            [java.sql.Wrapper]
            [java.sql.Connection]
            [java.sql.Statement]
            [java.sql.PreparedStatement]
            [java.sql.ResultSet]
            [java.sql.ResultSetMetaData]))

(def -login-timeout (atom 0))
(defn getLoginTimeout [] (deref -login-timeout))
(defn setLoginTimeout [n] (reset! -login-timeout n) nil)

(defn- sql-error [msg] (i/throw! "java.sql.SQLException" (str msg)))

(defn- exec [text params]
  (try (vec (host/sql-exec (str text) (vec params)))
       (catch :default e (sql-error (or (ex-message e) (str e))))))

(defn- columns [text]
  (try (host/sql-meta (str text))
       (catch :default e (sql-error (or (ex-message e) (str e))))))

(defn- leads-with? [text words]
  (let [t (s/lower-case (s/triml (str text)))
        t (loop [t t] (if (s/starts-with? t "(") (recur (s/triml (subs t 1))) t))]
    (some (fn [w] (s/starts-with? t w)) words)))

;; ── result sets ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- result-set [rows cols tables stmt]
  (i/new-object "org.sqlite.jdbc4.JDBC4ResultSet"
                {:rows rows :cols cols :tables tables :statement stmt
                 :state (atom {:i -1 :closed? false :was-null? false})}))

(defn- rows-result-set [rows stmt]
  (let [cols (if (seq rows) (vec (map str (keys (first rows)))) [])]
    (result-set rows cols (vec (map (fn [_] "") cols)) stmt)))

(defn- label-of [rs c]
  (if (number? c)
    (let [k (dec c)]
      (when-not (and (>= k 0) (< k (count (get rs :cols))))
        (sql-error (str "The column index is out of range: " c)))
      (nth (get rs :cols) k))
    (str c)))

(defn- rs-get [rs c]
  (let [st (get rs :state)
        row (get (get rs :rows) (get (deref st) :i))]
    (when (nil? row) (sql-error "ResultSet not positioned on a row"))
    (let [v (get row (label-of rs c))]
      (swap! st assoc :was-null? (nil? v))
      v)))

(defn- rs-meta [rs]
  (i/new-object "org.sqlite.jdbc4.JDBC4ResultSetMetaData" {:cols (get rs :cols) :tables (get rs :tables)}))

(i/register-class! "org.sqlite.jdbc4.JDBC4ResultSet"
  {:super "java.lang.Object" :interfaces ["java.sql.ResultSet"]
   :methods
   {"next"         (fn [this] (let [st (get this :state) k (inc (get (deref st) :i))]
                                (swap! st assoc :i k)
                                (< k (count (get this :rows)))))
    "getObject"    (fn ([this c] (rs-get this c)) ([this c t] (rs-get this c)))
    "getString"    (fn [this c] (let [v (rs-get this c)] (if (nil? v) nil (str v))))
    "getLong"      (fn [this c] (let [v (rs-get this c)] (if (nil? v) 0 (if (number? v) v (parse-long (str v))))))
    "getInt"       (fn [this c] (let [v (rs-get this c)] (if (nil? v) 0 (if (number? v) v (parse-long (str v))))))
    "getDouble"    (fn [this c] (let [v (rs-get this c)] (if (nil? v) 0.0 (if (number? v) v (parse-double (str v))))))
    "getBoolean"   (fn [this c] (let [v (rs-get this c)]
                                  (cond (nil? v) false (number? v) (not= 0 v) (boolean? v) v :else (= "true" (str v)))))
    "wasNull"      (fn [this] (get (deref (get this :state)) :was-null?))
    "getRow"       (fn [this] (inc (get (deref (get this :state)) :i)))
    "findColumn"   (fn [this label] (let [k (first (keep-indexed (fn [k c] (when (= c (str label)) k)) (get this :cols)))]
                                      (if (nil? k) (sql-error (str "no such column: " label)) (inc k))))
    "getMetaData"  (fn [this] (rs-meta this))
    "getStatement" (fn [this] (get this :statement))
    "close"        (fn [this] (swap! (get this :state) assoc :closed? true) nil)
    "isClosed"     (fn [this] (get (deref (get this :state)) :closed?))
    "getType"      (fn [this] 1003)
    "getConcurrency" (fn [this] 1007)
    "unwrap"       (fn [this c] this)
    "isWrapperFor" (fn [this c] false)}})

(i/register-class! "org.sqlite.jdbc4.JDBC4ResultSetMetaData"
  {:super "java.lang.Object" :interfaces ["java.sql.ResultSetMetaData"]
   :methods
   {"getColumnCount"     (fn [this] (count (get this :cols)))
    "getColumnLabel"     (fn [this k] (nth (get this :cols) (dec k)))
    "getColumnName"      (fn [this k] (nth (get this :cols) (dec k)))
    "getTableName"       (fn [this k] (or (get (get this :tables) (dec k)) ""))
    "getSchemaName"      (fn [this k] "")
    "getCatalogName"     (fn [this k] "")
    "getColumnType"      (fn [this k] 1111)
    "getColumnTypeName"  (fn [this k] "")
    "getColumnClassName" (fn [this k] "java.lang.Object")
    "isNullable"         (fn [this k] 2)
    "isAutoIncrement"    (fn [this k] false)
    "unwrap"             (fn [this c] this)
    "isWrapperFor"       (fn [this c] false)}})

;; ── statements ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn- statement [conn text keys?]
  (i/new-object "org.sqlite.jdbc4.JDBC4PreparedStatement"
                {:connection conn :sql text :keys? keys?
                 :state (atom {:params {} :result nil :update-count -1 :keys nil :batch [] :closed? false})}))

(defn- params-of [stmt]
  (let [ps (get (deref (get stmt :state)) :params)
        n (if (empty? ps) 0 (apply max (keys ps)))]
    (vec (map (fn [k] (get ps k)) (range 1 (inc n))))))

(defn- run-sql! [stmt text params]
  (let [rows (exec text params)
        query? (or (seq rows) (leads-with? text ["select" "with" "pragma" "values" "explain"]))
        st (get stmt :state)]
    (if query?
      (let [cm (columns text)
            cols (if (seq cm) (vec (map (fn [p] (str (first p))) cm)) (vec (map str (keys (first rows)))))
            tables (if (seq cm) (vec (map (fn [p] (str (or (second p) ""))) cm)) (vec (map (fn [_] "") cols)))]
        (swap! st assoc :result (result-set rows cols tables stmt) :update-count -1 :keys nil))
      (let [n (if (leads-with? text ["insert" "update" "delete" "replace"])
                (get (first (exec "SELECT changes() AS n" [])) "n" 0)
                0)
            ks (when (get stmt :keys?) (exec "SELECT last_insert_rowid() AS \"last_insert_rowid()\"" []))]
        (swap! st assoc :result nil :update-count n :keys ks)))
    (boolean query?)))

(defn- execute!
  ([stmt] (run-sql! stmt (get stmt :sql) (params-of stmt)))
  ([stmt text] (run-sql! stmt text [])))

(defn- set-param! [this k v] (swap! (get this :state) assoc-in [:params k] v) nil)

(i/register-class! "org.sqlite.jdbc4.JDBC4PreparedStatement"
  {:super "java.lang.Object" :interfaces ["java.sql.PreparedStatement"]
   :methods
   {"execute"          (fn ([this] (execute! this)) ([this text] (execute! this text)) ([this text x] (execute! this text)))
    "executeQuery"     (fn ([this] (execute! this) (or (get (deref (get this :state)) :result) (rows-result-set [] this)))
                         ([this text] (execute! this text) (or (get (deref (get this :state)) :result) (rows-result-set [] this))))
    "executeUpdate"    (fn ([this] (execute! this) (max 0 (get (deref (get this :state)) :update-count)))
                         ([this text] (execute! this text) (max 0 (get (deref (get this :state)) :update-count)))
                         ([this text x] (execute! this text) (max 0 (get (deref (get this :state)) :update-count))))
    "executeLargeUpdate" (fn [this] (execute! this) (max 0 (get (deref (get this :state)) :update-count)))
    "getResultSet"     (fn [this] (get (deref (get this :state)) :result))
    "getUpdateCount"   (fn [this] (get (deref (get this :state)) :update-count))
    "getLargeUpdateCount" (fn [this] (get (deref (get this :state)) :update-count))
    "getMoreResults"   (fn ([this] (swap! (get this :state) assoc :result nil :update-count -1) false)
                         ([this k] (swap! (get this :state) assoc :result nil :update-count -1) false))
    "getGeneratedKeys" (fn [this] (rows-result-set (or (get (deref (get this :state)) :keys) []) this))
    "setObject"        (fn ([this k v] (set-param! this k v)) ([this k v t] (set-param! this k v)))
    "setString"        (fn [this k v] (set-param! this k v))
    "setLong"          (fn [this k v] (set-param! this k v))
    "setInt"           (fn [this k v] (set-param! this k v))
    "setShort"         (fn [this k v] (set-param! this k v))
    "setDouble"        (fn [this k v] (set-param! this k v))
    "setFloat"         (fn [this k v] (set-param! this k v))
    "setBoolean"       (fn [this k v] (set-param! this k v))
    "setTimestamp"     (fn ([this k v] (set-param! this k (if (nil? v) nil (str v)))) ([this k v c] (set-param! this k (if (nil? v) nil (str v)))))
    "setDate"          (fn ([this k v] (set-param! this k (if (nil? v) nil (str v)))) ([this k v c] (set-param! this k (if (nil? v) nil (str v)))))
    "setNull"          (fn ([this k t] (set-param! this k nil)) ([this k t n] (set-param! this k nil)))
    "clearParameters"  (fn [this] (swap! (get this :state) assoc :params {}) nil)
    "addBatch"         (fn ([this] (swap! (get this :state) update :batch conj [(get this :sql) (params-of this)]) nil)
                         ([this text] (swap! (get this :state) update :batch conj [(str text) []]) nil))
    "executeBatch"     (fn [this] (let [b (get (deref (get this :state)) :batch)]
                                    (swap! (get this :state) assoc :batch [])
                                    (vec (map (fn [p] (run-sql! this (first p) (second p))
                                                (max 0 (get (deref (get this :state)) :update-count)))
                                              b))))
    "executeLargeBatch" (fn [this] (let [b (get (deref (get this :state)) :batch)]
                                     (swap! (get this :state) assoc :batch [])
                                     (vec (map (fn [p] (run-sql! this (first p) (second p))
                                                 (max 0 (get (deref (get this :state)) :update-count)))
                                               b))))
    "setQueryTimeout"  (fn [this n] nil)
    "setMaxRows"       (fn [this n] nil)
    "setFetchSize"     (fn [this n] nil)
    "setEscapeProcessing" (fn [this b] nil)
    "getConnection"    (fn [this] (get this :connection))
    "close"            (fn [this] (swap! (get this :state) assoc :closed? true) nil)
    "isClosed"         (fn [this] (get (deref (get this :state)) :closed?))
    "unwrap"           (fn [this c] this)
    "isWrapperFor"     (fn [this c] false)}})

;; ── connections ───────────────────────────────────────────────────────────────────────────────────────────────────
(defn- conn-state [c] (get c :state))

(defn- set-auto-commit! [c on?]
  (let [st (conn-state c) was (get (deref st) :auto-commit?) on? (boolean on?)]
    (when (not= was on?)
      (exec (if on? "COMMIT" "BEGIN") [])
      (swap! st assoc :auto-commit? on?))
    nil))

(defn- end-tx! [c verb]
  (when-not (get (deref (conn-state c)) :auto-commit?)
    (exec verb [])
    (exec "BEGIN" []))
  nil)

(defn- db-meta [c]
  (i/new-object "org.sqlite.jdbc4.JDBC4DatabaseMetaData" {:connection c}))

(i/register-class! "org.sqlite.jdbc4.JDBC4DatabaseMetaData"
  {:super "java.lang.Object" :interfaces ["java.sql.DatabaseMetaData"]
   :methods
   {"getDatabaseProductName"    (fn [this] "SQLite")
    "getDatabaseProductVersion" (fn [this] "3")
    "getDriverName"             (fn [this] "SQLite JDBC")
    "getDriverVersion"          (fn [this] "3")
    "getURL"                    (fn [this] (get (get this :connection) :url))
    "getUserName"               (fn [this] "")
    "getConnection"             (fn [this] (get this :connection))
    "supportsGetGeneratedKeys"  (fn [this] true)
    "supportsTransactions"      (fn [this] true)
    "unwrap"                    (fn [this c] this)
    "isWrapperFor"              (fn [this c] false)}})

(defn- prepare [c text & opts]
  (let [o (first opts)]
    (statement c (str text) (or (= o 1) (and (some? o) (not (number? o)) (seq o))))))

(i/register-class! "org.sqlite.jdbc4.JDBC4Connection"
  {:super "java.lang.Object" :interfaces ["java.sql.Connection"]
   :methods
   {"prepareStatement"  (fn ([this text] (prepare this text))
                          ([this text o] (prepare this text o))
                          ([this text a b] (prepare this text))
                          ([this text a b d] (prepare this text)))
    "createStatement"   (fn ([this] (statement this nil false))
                          ([this a b] (statement this nil false))
                          ([this a b d] (statement this nil false)))
    "setAutoCommit"     (fn [this on?] (set-auto-commit! this on?))
    "getAutoCommit"     (fn [this] (get (deref (conn-state this)) :auto-commit?))
    "commit"            (fn [this] (end-tx! this "COMMIT"))
    "rollback"          (fn ([this] (end-tx! this "ROLLBACK")) ([this sp] (end-tx! this "ROLLBACK")))
    "setReadOnly"       (fn [this b] (swap! (conn-state this) assoc :read-only? (boolean b)) nil)
    "isReadOnly"        (fn [this] (get (deref (conn-state this)) :read-only?))
    "setTransactionIsolation" (fn [this n] (swap! (conn-state this) assoc :isolation n) nil)
    "getTransactionIsolation" (fn [this] (get (deref (conn-state this)) :isolation))
    "getMetaData"       (fn [this] (db-meta this))
    "getCatalog"        (fn [this] nil)
    "getSchema"         (fn [this] nil)
    "getWarnings"       (fn [this] nil)
    "clearWarnings"     (fn [this] nil)
    "isValid"           (fn [this n] (not (get (deref (conn-state this)) :closed?)))
    "close"             (fn [this]
                          (let [st (conn-state this)]
                            (when (and (not (get (deref st) :closed?)) (not (get (deref st) :auto-commit?)))
                              (exec "COMMIT" []))
                            (swap! st assoc :closed? true :auto-commit? true))
                          nil)
    "isClosed"          (fn [this] (get (deref (conn-state this)) :closed?))
    "unwrap"            (fn [this c] this)
    "isWrapperFor"      (fn [this c] false)}})

;; the driver class next.jdbc's sqlite dbtype names: known, so clojure.lang.RT/loadClassForName finds it
(i/register-class! "org.sqlite.JDBC" {:super "java.lang.Object" :interfaces ["java.sql.Driver"]})

(defn getConnection
  "DriverManager.getConnection(url [, properties | user, password]): a connection to the host's database"
  ([url] (i/new-object "org.sqlite.jdbc4.JDBC4Connection"
                       {:url (str url)
                        :state (atom {:closed? false :auto-commit? true :read-only? false :isolation 8})}))
  ([url props] (getConnection url))
  ([url user password] (getConnection url)))
