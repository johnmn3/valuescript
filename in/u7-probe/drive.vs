;; u7's diagnostic driver, 2026-12-15 (ts/mailbox in/u7-probe/). Runs THE SESSION as toolchain/vs-build.vs eve-mint
;; runs it — the same launcher argv (vs-embed-native --exec-load abi --dir <ses>::/ <image> session lazy macros library
;; certs e000.vs), the same request stream (eve-requests!: ONE SOURCE FORM A REQUEST, each form written into <ses> as
;; e<i>_f<j>_<base>, `load <id> <len>\n<name>` per form in the list's order; every eve source reads the "clj" dialect,
;; so no dialect request is sent) — over the first <n> sources of <tree>/toolchain/eve-closure.txt, then the forms of
;; <probe> as one more source. No emit, no dump, no record is written. Prints the session's rc and every U7PROBE line
;; of its rows and err; the rows and err stay in <work>.
;; usage: bin/vs run drive.vs <tree> <n> <probe> <work> <image> <embedder>
(ns u7-probe-drive
  (:require [vs.toolchain.mintplan :as mp]
            [vs.host :as host]
            [vs.file :as file]
            [clojure.string :as str]))

(defn- pad [s k] (str (apply str (repeat (- k (count s)) "0")) s))
(defn- basename [p] (last (str/split p #"/")))

(defn- requests [srcs ses]   ;; eve-requests!' stream over srcs (absolute paths), its emit and dump left out
  (let [out (mp/buf) req (fn [op id p] (mp/buf-add! out (str op " " id " " (.-length p) "\n" p)))]
    (loop [i 0 id 0]
      (if (< i (count srcs))
        (let [src (nth srcs i) t (file/read-file src) [ss es] (mp/split-forms t) pre (str "e" (pad (str (inc i)) 3))
              id (loop [j 0 id id]
                   (if (< j (mp/buf-n ss))
                     (let [nm (str pre "_f" (pad (str j) 4) "_" (basename src)) id (inc id)]
                       (file/write-file (str ses "/" nm) (.slice t (mp/buf-get ss j) (mp/buf-get es j)))
                       (req "load" id nm)
                       (recur (inc j) id))
                     id))]
          (recur (inc i) id))
        [(mp/buf-str out) id]))))

(let [[tree n probe w img embed] (vec *command-line-args*)
      srcs (vec (take (parse-long n) (remove (fn [l] (= l "")) (str/split-lines (file/read-file (str tree "/toolchain/eve-closure.txt"))))))
      ses (str w "/r0")
      _ (host/proc-run ["mkdir" "-p" ses] {})
      [reqs last-id] (requests (conj (mapv (fn [s] (str tree "/" s)) srcs) probe) ses)
      _ (file/write-file (str w "/reqs") reqs)
      _ (println (str "u7-probe: " (count srcs) " sources + the probe, " last-id " requests · image " img " · work " w))
      r (host/proc-run [embed "--exec-load" "abi" "--dir" (str ses "::/") img "session" "lazy" "macros" "library" "certs" "e000.vs"]
                       {:in :text :in-text reqs :out :file :out-file (str w "/rows") :err :file :err-file (str w "/err")})
      lines (fn [p] (filter (fn [l] (str/includes? l "U7PROBE")) (str/split-lines (file/read-file p))))]
  (println (str "u7-probe: session rc " (:exit r)))
  (doseq [l (lines (str w "/rows"))] (println "rows:" l))
  (doseq [l (lines (str w "/err"))] (println "err:" l))
  (doseq [l (take 20 (filter (fn [l] (str/starts-with? l "E ")) (str/split-lines (file/read-file (str w "/rows")))))]
    (println "E-row:" l)))
;; v2: the probe also writes its lines to the session's root (<work>/r0/u7probe.out)
(let [[_ _ _ w] (vec *command-line-args*)
      p (str w "/r0/u7probe.out")
      t (try (file/read-file p) (catch Throwable e nil))]
  (if (nil? t)
    (println "u7-probe: no" p)
    (doseq [l (str/split-lines t)] (println "out:" l))))
