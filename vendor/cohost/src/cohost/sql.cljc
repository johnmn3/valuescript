(ns cohost.sql
  "The java.sql surface Clojure programs call (next.jdbc, clojure.java.jdbc) -- DriverManager, Connection,
   Statement / PreparedStatement, ResultSet, ResultSetMetaData, DatabaseMetaData -- behind cohost's Java shim, backed by
   the host's SQL leaf through the adapter's contract: :sql-exec is one statement over the host's database with
   positional parameters, answering its rows as maps {column value} (ValueScript: vs.host/sql-exec, the native host's
   SQLite and a Durable Object's ctx.storage.sql). Where the leaf is absent, available? is false and the shim leaves
   java.sql to the host, as before.

   One database per host: a jdbc URL names it to the program, the host decides which file it is (VS_HOST_SQL on the
   native host). Transactions are the database's own statements (BEGIN / COMMIT / ROLLBACK); an update count is
   SQLite's changes(), a generated key last_insert_rowid() (sqlite-jdbc's column name). A column's order is the order
   of the row map's keys, which the leaf's JSON object fixes; a statement with no rows has no columns.

   Values of the layer are plain maps tagged :cohost/kind with their mutable state in an atom, as cohost.http's are."
  (:require [cohost.adapter :as host]))

(defn available? [] (boolean (host/sql-exec-leaf)))

(defn- sql-error [msg]
  (throw (host/ex* 'java.sql.SQLException (str msg))))

(defn- exec [text params]
  (let [leaf (host/sql-exec-leaf)]
    (when-not leaf (sql-error "no SQL leaf on this host"))
    (try (vec (leaf text (vec params)))
         (catch #?(:cljs :default :lpy Exception :cljr Exception :cljd dynamic :default Throwable) e
           (sql-error (or (ex-message e) (str e)))))))

(defn- kind? [k x] (and (map? x) (= k (:cohost/kind x))))
(defn connection? [x] (kind? ::connection x))
(defn statement? [x] (kind? ::statement x))
(defn result-set? [x] (kind? ::result-set x))
(defn rs-meta? [x] (kind? ::rs-meta x))
(defn db-meta? [x] (kind? ::db-meta x))
(defn value? [x] (and (map? x) (contains? #{::connection ::statement ::result-set ::rs-meta ::db-meta} (:cohost/kind x))))

;; ---------------------------------------------------------------------------
;; DriverManager

(defn get-connection
  "DriverManager.getConnection(url [, user, password | props]): a connection to the host's database"
  [url & _]
  (when-not (available?) (sql-error (str "No suitable driver found for " url)))
  {:cohost/kind ::connection :url (str url) :state (atom {:closed? false :auto-commit? true :read-only? false})})

;; ---------------------------------------------------------------------------
;; result sets

(defn- result-set [rows stmt]
  (let [cols (if (seq rows) (vec (map str (keys (first rows)))) [])]
    {:cohost/kind ::result-set :rows rows :cols cols :statement stmt
     :state (atom {:i -1 :closed? false :was-null? false})}))

(defn rs-next! [rs]
  (let [st (:state rs) i (inc (:i @st))]
    (swap! st assoc :i i)
    (< i (count (:rows rs)))))

(defn- column-label [rs c]
  (if (number? c)
    (let [i (dec (long c))]
      (when-not (< -1 i (count (:cols rs))) (sql-error (str "The column index is out of range: " c)))
      (nth (:cols rs) i))
    (str c)))

(defn rs-get
  "ResultSet.getObject(column index | label)"
  [rs c]
  (let [st @(:state rs) row (get (:rows rs) (:i st))]
    (when (nil? row) (sql-error "ResultSet not positioned on a row"))
    (let [v (get row (column-label rs c))]
      (swap! (:state rs) assoc :was-null? (nil? v))
      v)))

(defn rs-get-string [rs c] (let [v (rs-get rs c)] (when-not (nil? v) (str v))))
(defn rs-get-long [rs c] (let [v (rs-get rs c)] (cond (nil? v) 0 (number? v) (long v) :else (host/parse-long* (str v)))))
(defn rs-get-double [rs c] (let [v (rs-get rs c)] (cond (nil? v) 0.0 (number? v) (double v) :else (host/parse-double* (str v)))))
(defn rs-get-boolean [rs c] (let [v (rs-get rs c)] (cond (nil? v) false (number? v) (not= 0 v) (boolean? v) v :else (= "true" (str v)))))
(defn rs-was-null? [rs] (:was-null? @(:state rs)))
(defn rs-close! [rs] (swap! (:state rs) assoc :closed? true) nil)
(defn rs-closed? [rs] (:closed? @(:state rs)))
(defn rs-row [rs] (inc (:i @(:state rs))))
(defn rs-find-column [rs label]
  (let [i (first (keep-indexed (fn [i c] (when (= c (str label)) i)) (:cols rs)))]
    (if i (inc i) (sql-error (str "no such column: " label)))))

(defn rs-meta [rs] {:cohost/kind ::rs-meta :cols (:cols rs)})
(defn meta-column-count [m] (count (:cols m)))
(defn meta-column-label [m i] (nth (:cols m) (dec (long i))))
(defn meta-table-name [_ _] "")
(defn meta-column-type [_ _] 1111)          ; java.sql.Types/OTHER: the leaf answers values, not declared types
(defn meta-column-type-name [_ _] "")

;; ---------------------------------------------------------------------------
;; statements

(def ^:private RETURN_GENERATED_KEYS 1)

(defn create-statement [conn & _]
  {:cohost/kind ::statement :connection conn :sql nil :keys? false
   :state (atom {:params (sorted-map) :result nil :update-count -1 :batch [] :closed? false :keys nil})})

(defn prepare-statement
  "Connection.prepareStatement(sql [, autoGeneratedKeys | columnIndexes | columnNames])"
  [conn sql & [k]]
  (assoc (create-statement conn) :sql (str sql)
         :keys? (boolean (or (= k RETURN_GENERATED_KEYS) (and (some? k) (not (number? k)))))))

(defn set-param! [stmt i v] (swap! (:state stmt) update :params assoc (long i) v) nil)
(defn clear-params! [stmt] (swap! (:state stmt) assoc :params (sorted-map)) nil)

(defn- params-of [stmt]
  (let [ps (:params @(:state stmt))]
    (vec (for [i (range 1 (inc (if (seq ps) (apply max (keys ps)) 0)))] (get ps i)))))

(defn- leads-with? [s words]
  (let [t (host/lower-case (str s))
        t (loop [t t] (if (and (seq t) (contains? #{" " "\n" "\t" "\r" "("} (subs t 0 1))) (recur (subs t 1)) t))]
    (some (fn [p] (and (>= (count t) (count p)) (= p (subs t 0 (count p))))) words)))

(defn- query-text? [s] (leads-with? s ["select" "with" "pragma" "values" "explain"]))
;; an update count is DML's (SQLite's changes()); DDL and the rest count 0, as sqlite-jdbc reports
(defn- dml-text? [s] (leads-with? s ["insert" "update" "delete" "replace"]))

(defn- run-sql! [stmt text params]
  (let [rows (exec text params)
        query? (or (seq rows) (query-text? text))
        st (:state stmt)]
    (if query?
      (swap! st assoc :result (result-set rows stmt) :update-count -1 :keys nil)
      (let [n (if (dml-text? text) (get (first (exec "SELECT changes() AS n" [])) "n" 0) 0)
            ks (when (:keys? stmt) (exec "SELECT last_insert_rowid() AS \"last_insert_rowid()\"" []))]
        (swap! st assoc :result nil :update-count (long n) :keys ks)))
    (boolean query?)))

(defn execute!
  "Statement.execute([sql]): true when the statement answered rows (a result set), false for an update count"
  ([stmt] (run-sql! stmt (:sql stmt) (params-of stmt)))
  ([stmt sql & _] (run-sql! stmt (str sql) [])))

(defn execute-query! [stmt & [sql]]
  (if sql (execute! stmt sql) (execute! stmt))
  (or (:result @(:state stmt)) (result-set [] stmt)))

(defn execute-update! [stmt & [sql & _]]
  (if sql (execute! stmt sql) (execute! stmt))
  (max 0 (:update-count @(:state stmt))))

(defn result-set-of [stmt] (:result @(:state stmt)))
(defn update-count [stmt] (:update-count @(:state stmt)))
(defn more-results! [stmt & _] (swap! (:state stmt) assoc :result nil :update-count -1) false)
(defn generated-keys [stmt] (result-set (or (:keys @(:state stmt)) []) stmt))

(defn add-batch! [stmt & [sql]]
  (swap! (:state stmt) update :batch conj (if sql [(str sql) []] [(:sql stmt) (params-of stmt)]))
  nil)

(defn execute-batch! [stmt]
  (let [b (:batch @(:state stmt))]
    (swap! (:state stmt) assoc :batch [])
    (vec (for [[text ps] b]
           (do (run-sql! stmt text ps) (max 0 (:update-count @(:state stmt))))))))

(defn statement-close! [stmt] (swap! (:state stmt) assoc :closed? true) nil)
(defn statement-closed? [stmt] (:closed? @(:state stmt)))
(defn statement-connection [stmt] (:connection stmt))

;; ---------------------------------------------------------------------------
;; connections

(defn set-auto-commit! [conn on?]
  (let [st (:state conn) was (:auto-commit? @st) on? (boolean on?)]
    (when (not= was on?)
      (exec (if on? "COMMIT" "BEGIN") [])
      (swap! st assoc :auto-commit? on?))
    nil))

(defn auto-commit? [conn] (:auto-commit? @(:state conn)))

(defn commit! [conn]
  (when-not (auto-commit? conn) (exec "COMMIT" []) (exec "BEGIN" []))
  nil)

(defn rollback! [conn & _]
  (when-not (auto-commit? conn) (exec "ROLLBACK" []) (exec "BEGIN" []))
  nil)

(defn connection-close! [conn]
  (when-not (auto-commit? conn) (exec "ROLLBACK" []) (swap! (:state conn) assoc :auto-commit? true))
  (swap! (:state conn) assoc :closed? true)
  nil)

(defn connection-closed? [conn] (:closed? @(:state conn)))
(defn set-read-only! [conn on?] (swap! (:state conn) assoc :read-only? (boolean on?)) nil)
(defn read-only? [conn] (:read-only? @(:state conn)))

(defn db-meta [conn] {:cohost/kind ::db-meta :connection conn})
(defn db-product-name [_] "SQLite")
(defn db-url [m] (:url (:connection m)))
