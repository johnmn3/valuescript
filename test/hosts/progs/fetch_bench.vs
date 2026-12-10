(ns fetch-bench
  "U1's measure: FETCH_BENCH_N (default 1000) GETs of a FETCH_BENCH_SIZE-byte body (default 4096; the fixture's /blob/<n>
   at $FIXTURE_PORT) through vs.host/fetch-all, each body ending as a binary — once with :as :b64 (base64 text over the
   bridge, decoded in the program, as the mirror's page did) and once with :as :bytes (the raw bytes, THE WIRE). Prints
   one line a mode: `bench:<mode>|<n>|<ms>|<bytes received>|<all equal>`; the driver (or a person) reads the lines."
  (:require [vs.host :as host]
            [vs.base.bin :as b]))

(def base (str "http://127.0.0.1:" (System/getenv "FIXTURE_PORT")))
(def n (let [v (System/getenv "FETCH_BENCH_N")] (if (some? v) (parse-long v) 1000)))
(def size (let [v (System/getenv "FETCH_BENCH_SIZE")] (if (some? v) (parse-long v) 4096)))
(def url (str base "/blob/" size))
(def want (let [r (host/fetch url {:as :bytes})] (:body r)))

(defn run [mode]
  (let [t0 (System/currentTimeMillis)
        rs (host/fetch-all (vec (repeat n [url {:as mode}])))
        bodies (mapv (fn [r] (if (= mode :b64) (b/from-b64 (:body r)) (:body r))) rs)
        ms (- (System/currentTimeMillis) t0)]
    (println (str "bench:" (name mode) "|" n "|" ms "|" (reduce + 0 (map count bodies)) "|"
                  (every? (fn [x] (= x want)) bodies)))))

(run :b64)
(run :bytes)
(run :b64)
(run :bytes)
