(ns vs-term-browser-mesh
  "mesh.vs — the browser mesh's construction, in VS: the page program of a mesh site (/program.wasm, run by the page
   host dom.js like any page program, with every family dom.js serves) that puts a thread-transformed VS program
   (/threads.wasm and its sidecar /threads.tcb.json: toolchain/wasm-threads/transform.py's module, or the mesh link's) on
   Web Workers over one shared memory. The page's bridge (mesh.js, the vs.host family `mesh`) offers its steps — load
   the module and make the memory, spawn an instance (with or without an fd 0 ring), call an export on a thread, take the
   threads' vs.host frames, feed a thread's fd 0, stop a thread — and holds no count and no role (operator, chat-peer
   IMPL-PLAN §U4: \"The mesh construction should be handled by logic in VS.\"). This program decides them, in THE MESH
   PROTOCOL's order (transform.py; the Node host toolchain/wasm-threads/mesh.mjs and the wasmtime host
   src/term/hosts/wasmtime/vs-mesh run the same steps):

     1. the count: the page's `workers=N`, else the platform's cores (the bridge's `cores`), within 1 .. the sidecar's
        max_workers; the program's argv: `program` and the page's `args=a,b` (each percent-decoded); its environment:
        the page program's (VS_HOST_OPS without `mesh`, VS_DOM, VS_DOM_HREF, VS_DOM_W, VS_DOM_H) and VS_MESH_WORKERS;
     2. N+1 instances, every one existing before any thread runs — instantiation re-executes the module's active data
        segments into the shared memory — each with an fd 0 ring: every thread is served the page;
     3. threads 1..N stamp their ids: `_initialize` when exported, `vs_mesh_set_worker_id(k)`, then the sidecar's setters
        that the module exports, `alloc_set_current_thread_id` taking k+1 and the rest k (mesh.mjs's order and values);
     4. thread 0 runs `vs_thread_init(N)`; threads 1..N enter `vs_worker_loop(tcb_base, k-1)` — workers first — then
        thread 0 enters `_start`, the program;
     5. while the program runs, THE PAGE: a thread's vs.host op is made by this program as its own op of the same family
        (dom.js serves it) and its answer fed to that thread's fd 0 under the thread's rid; an op of a family the page
        does not serve is answered as an error naming it; the page's events (evedom callbacks, worker messages) go to
        thread 0, the program's main thread, whose run loop takes them (vs.dom run!);
     6. a worker whose loop ends before main does — a trap, or status 1 (the globals image main published does not
        match this module) — fails the run at once, named (`vs-mesh: crash: …`, exit 134 for a trap, 1 otherwise);
     7. when `_start` ends (returned: 0; proc_exit: its code; a trap: 134, named) `vs_mesh_shutdown` sets the flag and
        wakes every worker; the workers' loops are given 2000 ms to end, then every thread is stopped and this program
        exits with main's code.

   Every line this program writes is the host's (`vs-mesh: …` on stderr); the threads' own output goes to the page as
   they write it."
  (:require [vs.host :as host]
            [vs.cljs.json :as json]
            [clojure.string :as str]))

(def GRACE-MS 2000)

(defn- say [s] (binding [*out* *err*] (println (str "vs-mesh: " s)) (flush)))

(defn- crash [code s] (say (str "crash: " s)) (System/exit code))

;; ── the page's query: workers=N, args=a,b ───────────────────────────────────────────────────────────────────────
(def -hex "0123456789abcdef")

(defn- hexval [c] (str/index-of -hex (str/lower-case (str c))))

(defn pct-decode
  "s with each %XX (an ASCII byte) read as its character, and + as a space"
  [s]
  (loop [i 0 acc []]
    (if (>= i (count s))
      (apply str acc)
      (let [c (subs s i (inc i))]
        (cond
          (and (= c "%") (<= (+ i 3) (count s)) (hexval (subs s (inc i) (+ i 2))) (hexval (subs s (+ i 2) (+ i 3))))
          (recur (+ i 3) (conj acc (str (char (+ (* 16 (hexval (subs s (inc i) (+ i 2)))) (hexval (subs s (+ i 2) (+ i 3))))))))
          (= c "+") (recur (inc i) (conj acc " "))
          :else (recur (inc i) (conj acc c)))))))

(defn query
  "the query of `href` as a map of name -> raw value"
  [href]
  (let [q (second (str/split (first (str/split (or href "") #"#")) #"\?"))]
    (if (or (nil? q) (= q ""))
      {}
      (reduce (fn [m kv]
                (let [[k v] (str/split kv #"=")]
                  (if (or (nil? k) (= k "")) m (assoc m k (or v "")))))
              {} (str/split q #"&")))))

(defn worker-count
  "the mesh's worker count: `asked` (the page's workers=, a string or nil), else `cores`; within 1 .. max-workers"
  [asked cores max-workers]
  (let [n (or (when (and asked (re-matches #"[0-9]+" asked)) (parse-long asked)) cores 1)]
    (max 1 (min n max-workers))))

(defn program-args [raw]
  (if (or (nil? raw) (= raw "")) [] (mapv pct-decode (remove (fn [s] (= s "")) (str/split raw #",")))))

;; ── the bridge's steps ──────────────────────────────────────────────────────────────────────────────────────────
(defn- call! "asks thread k to enter `export` with the i32 args: the request's rid" [k export & args]
  (host/request! (into [:mesh :call k export] args)))

(defn- outcome "the end of a call: {\"v\" n} returned, {\"exit\" c} proc_exit, {\"trap\" why}" [rid]
  (host/value-of (host/await! rid)))

(defn- call-ok!
  "thread k enters `export` and returns; anything else fails the run, named"
  [k export & args]
  (let [o (outcome (apply call! k export args))]
    (when-not (contains? o "v")
      (crash 1 (str "thread " k ": " export " did not return: " (pr-str o))))
    (get o "v")))

(defn- worker-failure
  "the crash a worker's loop ending as `o` is, or nil when it ended as asked (status 0)"
  [k o]
  (cond
    (contains? o "trap") [134 (str "worker " k " trapped: " (get o "trap"))]
    (contains? o "exit") [(get o "exit") (str "worker " k ": proc_exit " (get o "exit") " inside the worker loop")]
    (not= 0 (get o "v")) [1 (str "worker " k ": the globals image main published does not match this module (vs_worker_loop "
                                 "status " (get o "v") "); the module and its sidecar are out of step")]
    :else nil))

(defn- main-code [o]
  (cond
    (contains? o "exit") (get o "exit")
    (contains? o "trap") (do (say (str "crash: main trapped: " (get o "trap"))) 134)
    :else 0))

;; ── the page, served to the threads ─────────────────────────────────────────────────────────────────────────────
(def -next (atom nil))      ; the `mesh next` in flight
(def -relayed (atom {}))    ; this program's rid -> [thread, the thread's rid]

;; the page's event families: a callback's call or release (evedom), a page worker's message (wkr), a page event (dom)
(def PAGE-EVENTS [:evedom :wkr :dom])

(defn- feed! "message `m` as one line on thread k's fd 0" [k m]
  (host/op! [:mesh :feed k (str (json/write-str m) "\n")]))

(defn- relay!
  "thread k's frame [rid family verb arg …] made as this program's own op; an unserved family answered as an error"
  [k rid op]
  (let [family (keyword (str (first op)))
        mine (into [family] (rest op))]
    (if (and (host/serves? family) (not= family :mesh))
      (if (nil? rid)
        (host/op! mine)
        (swap! -relayed assoc (host/request! mine) [k rid]))
      (when (some? rid)
        (feed! k {"t" "ans" "r" rid
                  "error" (str "this page serves thread " k " no op family " (first op))})))))

(defn- serve-threads!
  "everything filed since the last pump: the threads' new frames relayed, the answers to relayed ops fed back to their
   threads, the page's events fed to thread 0"
  []
  (when-let [m (host/answer (deref -next))]
    (reset! -next (host/request! [:mesh :next]))
    (doseq [f (host/value-of m)]
      (relay! (long (get f "thread")) (get f "rid") (get f "op"))))
  (doseq [[mine [k rid]] (deref -relayed)]
    (when-let [a (host/answer mine)]
      (swap! -relayed dissoc mine)
      (feed! k (assoc a "r" rid))))
  (doseq [fam PAGE-EVENTS]
    (doseq [e (host/take-events! fam)]
      (feed! 0 e))))

(defn- page-env
  "the threads' environment: the page program's own announcement and page (VS_HOST_OPS without `mesh`; VS_DOM …)"
  [n]
  (let [ops (remove (fn [f] (contains? #{"" "mesh"} f)) (str/split (or (System/getenv "VS_HOST_OPS") "") #","))]
    (into ["VS_HOST=browser-mesh" (str "VS_MESH_WORKERS=" n) (str "VS_HOST_OPS=" (str/join "," ops))]
          (keep (fn [k] (when-let [v (System/getenv k)] (str k "=" v))) ["VS_DOM" "VS_DOM_HREF" "VS_DOM_W" "VS_DOM_H"]))))

(defn run []
  (let [q (query (or (System/getenv "VS_DOM_HREF") (System/getenv "VS_PAGE_HREF")))
        side (host/value! [:mesh :load "threads.wasm" "threads.tcb.json"])
        n (worker-count (get q "workers") (get side "cores") (get side "max_workers"))
        argv (into ["program"] (program-args (get q "args")))
        env (page-env n)
        tcb (get side "tcb_base")
        ;; 2. every instance before any thread runs (spawned together; each answer is an instance that exists)
        spawned (mapv (fn [rid] (host/value-of (host/await! rid)))
                      (mapv (fn [_] (host/request! [:mesh :spawn argv env true])) (range (inc n))))
        exports (fn [k] (set (get (nth spawned k) "exports")))]
    ;; 3. the workers' ids
    (doseq [k (range 1 (inc n))]
      (when (contains? (exports k) "_initialize") (call-ok! k "_initialize"))
      (call-ok! k "vs_mesh_set_worker_id" k)
      (doseq [s (get side "setters")]
        (when (contains? (exports k) s)
          (call-ok! k s (if (= s "alloc_set_current_thread_id") (inc k) k)))))
    ;; 4. the TCB, the workers' loops, then the program
    (call-ok! 0 "vs_thread_init" n)
    (reset! -next (host/request! [:mesh :next]))
    (let [loops (into {} (map (fn [k] [(call! k "vs_worker_loop" tcb (dec k)) k]) (range 1 (inc n))))
          main (call! 0 "_start")
          ;; 5. the page served; 6. until main ends, a worker's loop that ends first is the run's failure
          code (loop []
                 (serve-threads!)
                 (let [m (host/answer main)]
                   (if m
                     (main-code (host/value-of m))
                     (do (doseq [[rid k] loops]
                           (let [a (host/answer rid)]
                             (when a
                               (let [f (worker-failure k (host/value-of a))]
                                 (if f
                                   (crash (first f) (second f))
                                   (crash 1 (str "worker " k ": its loop ended before main finished")))))))
                         (when-not (host/open?) (crash 1 "the page closed the mesh"))
                         (host/pump! nil)
                         (recur)))))]
      ;; 7. shutdown: the flag and the wake-ups, then the workers' loops up to the grace, then every thread stopped
      (call-ok! 0 "vs_mesh_shutdown")
      (let [deadline (+ (System/currentTimeMillis) GRACE-MS)]
        (loop [left loops]
          (when (and (seq left) (< (System/currentTimeMillis) deadline))
            (serve-threads!)
            (let [left (reduce (fn [acc [rid k]]
                                 (let [a (host/answer rid)]
                                   (if a
                                     (let [f (worker-failure k (host/value-of a))]
                                       (when f (crash (first f) (second f)))
                                       (dissoc acc rid))
                                     acc)))
                               left left)]
              (when (seq left) (host/pump! (max 1 (- deadline (System/currentTimeMillis)))))
              (recur left)))))
      (doseq [k (range (inc n))] (host/op! [:mesh :stop k]))
      (flush)
      code)))

(System/exit (run))
