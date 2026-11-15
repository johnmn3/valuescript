(ns bench.router
  "Router benchmark — comparable to ruuter BENCHMARKS.md.

   Tests vs.http.router performance across 3 route set sizes:
     Small (5 routes): literal, params, nested params, wildcard
     Medium (52 routes): 1 literal + 50 parameterized + 1 catch-all
     Large (202 routes): 1 literal + 200 parameterized + 1 catch-all

   Methodology: 2s warmup, 5s measurement. Reports ops/sec.
   Compare to: JVM ~9.8M, CLJS ~1.3M, BB ~1.1M, Jank ~962K.

   Run:
     cd valuescript && vs bench/router_bench.vs"
  (:require [vs.http.router :as router]))

;; ---------------------------------------------------------------------------
;; Route generation
;; ---------------------------------------------------------------------------

(defn noop [_] {:status 200})

(defn small-routes []
  [["/"                          {:get noop}]
   ["/about"                     {:get noop}]
   ["/users/:id"                 {:get noop}]
   ["/users/:id/posts/:post-id"  {:get noop}]
   ["/files/*path"               {:get noop}]])

(defn medium-routes []
  (into [["/" {:get noop}]]
        (concat
          (mapv (fn [i] [(str "/section-" i "/:id") {:get noop}]) (range 50))
          [["/catch-all/*path" {:get noop}]])))

(defn large-routes []
  (into [["/" {:get noop}]]
        (concat
          (mapv (fn [i] [(str "/section-" i "/:id") {:get noop}]) (range 200))
          [["/catch-all/*path" {:get noop}]])))

;; ---------------------------------------------------------------------------
;; Benchmark harness
;; ---------------------------------------------------------------------------

(defn now-ms [] (System/currentTimeMillis))

(defn bench [name handler request warmup-ms measure-ms]
  ;; Warmup
  (let [warm-end (+ (now-ms) warmup-ms)]
    (loop []
      (handler request)
      (when (< (now-ms) warm-end)
        (recur))))
  ;; Measure
  (let [measure-end (+ (now-ms) measure-ms)]
    (loop [ops 0]
      (handler request)
      (if (< (now-ms) measure-end)
        (recur (inc ops))
        (let [ops-per-sec (Math/round (double (/ ops (/ measure-ms 1000))))
              ns-per-op   (Math/round (double (/ (* measure-ms 1000000) ops)))]
          (println (str "  "
                        (.padEnd name 42)
                        (.toLocaleString ops-per-sec "en-US")
                        " ops/sec  ("
                        (.toLocaleString ns-per-op "en-US")
                        " ns/op)"))
          ops-per-sec)))))

(defn req [path]
  {:request-method :get :path path})

;; ---------------------------------------------------------------------------
;; Run
;; ---------------------------------------------------------------------------

(println "=== ValueScript Router Benchmark ===")
(println (str "Host: " (or (System/getenv "VS_HOST") "wasmtime")))
(println "Warmup: 2s, Measure: 5s")
(println "")

;; Small routes (5)
(println "--- Small (5 routes) ---")
(let [h (router/router (small-routes))]
  (bench "literal first (/)"               h (req "/") 2000 5000)
  (bench "literal middle (/about)"         h (req "/about") 2000 5000)
  (bench "param (/users/42)"               h (req "/users/42") 2000 5000)
  (bench "nested param (/users/1/posts/2)" h (req "/users/1/posts/2") 2000 5000)
  (bench "wildcard (/files/a/b/c)"         h (req "/files/a/b/c") 2000 5000)
  (bench "404 miss (/nope)"                h (req "/nope") 2000 5000))
(println "")

;; Medium routes (52)
(println "--- Medium (52 routes) ---")
(let [h (router/router (medium-routes))]
  (bench "literal first (/)"               h (req "/") 2000 5000)
  (bench "param first (/section-0/42)"     h (req "/section-0/42") 2000 5000)
  (bench "param middle (/section-25/42)"   h (req "/section-25/42") 2000 5000)
  (bench "param last (/section-49/42)"     h (req "/section-49/42") 2000 5000)
  (bench "wildcard (/catch-all/x/y)"       h (req "/catch-all/x/y") 2000 5000)
  (bench "404 miss (/nope)"                h (req "/nope") 2000 5000))
(println "")

;; Large routes (202)
(println "--- Large (202 routes) ---")
(let [h (router/router (large-routes))]
  (bench "literal first (/)"               h (req "/") 2000 5000)
  (bench "param first (/section-0/42)"     h (req "/section-0/42") 2000 5000)
  (bench "param middle (/section-100/42)"  h (req "/section-100/42") 2000 5000)
  (bench "param last (/section-199/42)"    h (req "/section-199/42") 2000 5000)
  (bench "wildcard (/catch-all/x/y/z)"     h (req "/catch-all/x/y/z") 2000 5000)
  (bench "404 miss (/nope)"                h (req "/nope") 2000 5000))
