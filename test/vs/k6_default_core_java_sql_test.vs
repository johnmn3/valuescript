(ns k6-default-core-java-sql-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.cohost.leaves]))

;; K6 (docs/cohost-in-vs/K6-SCOPE.md, usermanager's JDBC): on THE DEFAULT CORE, java.sql is cohost.sql behind
;; cohost.shim's Java entries, over the host adapter's :sql-exec (src/vs/cohost/leaves.vs installs it ->
;; vs.host/sql-exec, the native host's SQLite: vs-bridge-sql.h, VS_HOST_SQL, an in-memory database by default).
;; MEASURED before: the shim had no DriverManager, Connection, PreparedStatement or ResultSet entry, so next.jdbc's
;; first getConnection fell to the host, which has no java.sql.

(defn- rows [rs]
  (let [md (.getMetaData rs) n (.getColumnCount md)]
    (loop [out []]
      (if (.next rs)
        (recur (conj out (into {} (for [i (range 1 (inc n))] [(.getColumnLabel md i) (.getObject rs i)]))))
        out))))

(deftest a-connection-runs-statements
  (let [c (java.sql.DriverManager/getConnection "jdbc:sqlite::memory:")]
    (testing "DDL and an update count"
      (let [s (.createStatement c)]
        (is (false? (.execute s "CREATE TABLE person (id INTEGER PRIMARY KEY, name TEXT, age INTEGER)")))
        (is (= 0 (.getUpdateCount s)))))
    (testing "a prepared insert: its count and its generated key"
      (let [ps (.prepareStatement c "INSERT INTO person (name, age) VALUES (?, ?)" 1)]
        (.setString ps 1 "Ada")
        (.setLong ps 2 36)
        (is (= 1 (.executeUpdate ps)))
        (let [k (.getGeneratedKeys ps)]
          (is (true? (.next k)))
          (is (= 1 (.getLong k 1))))
        (.setString ps 1 "Grace")
        (.setObject ps 2 nil)
        (is (= 1 (.executeUpdate ps)))))
    (testing "a query: rows, labels, nulls"
      (let [ps (.prepareStatement c "SELECT id, name, age FROM person ORDER BY id")
            rs (.executeQuery ps)]
        (is (= [{"id" 1 "name" "Ada" "age" 36} {"id" 2 "name" "Grace" "age" nil}] (rows rs)))))
    (testing "getString, getLong by label, wasNull"
      (let [rs (.executeQuery (.createStatement c) "SELECT name, age FROM person WHERE id = 2")]
        (is (true? (.next rs)))
        (is (= "Grace" (.getString rs "name")))
        (is (= 0 (.getLong rs "age")))
        (is (true? (.wasNull rs)))
        (is (false? (.next rs)))))
    (testing "a transaction rolls back"
      (.setAutoCommit c false)
      (is (false? (.getAutoCommit c)))
      (.executeUpdate (.createStatement c) "DELETE FROM person")
      (.rollback c)
      (.setAutoCommit c true)
      (let [rs (.executeQuery (.createStatement c) "SELECT count(*) AS n FROM person")]
        (.next rs)
        (is (= 2 (.getLong rs "n")))))
    (testing "an error is a SQLException"
      (is (thrown? Exception (.executeQuery (.createStatement c) "SELECT * FROM no_such_table"))))
    (testing "close"
      (.close c)
      (is (true? (.isClosed c))))))
