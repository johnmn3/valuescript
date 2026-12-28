(ns seat-native-test
  "A program's Java seat is built beside the launch and awaited before a launch is kept or the program starts (vs.main.seat
   begin!, native!, whole!): the launch goes on once the namespaces stand, a builder that ends early leaves nothing a later launch
   takes for a seat, and the program's first call into a seat builds nothing. The engine and the builder here are the system's
   small programs: /usr/bin/true answers as a native build that came about, /usr/bin/false as one that did not; cat says that
   the namespaces stand and ends, sed says it and writes the module."
  (:require [clojure.test :refer [deftest is]]
            [vs.main.fs :as fs]
            [vs.main.seat :as seat]))

(def dir (str (or (System/getenv "PWD") "") "/build/seat-native-" (System/currentTimeMillis)))
(defn- ctx [aot k] {:pwd "/" :memo (atom {}) :sink-err (atom "") :env {"VS_AOT" aot "VS_JAVA_ROOTS" (str "/nowhere:" dir "/" k "/seat.vs-src")}})
(doseq [k ["a" "b" "c"]] (fs/mkdirs (str dir "/" k "/seat.vs-src")) (when-not (= k "c") (fs/write-file (str dir "/" k "/seat.wasm") "")))

(deftest a-build-that-came-about-says-nothing
  (let [c (ctx "/usr/bin/true" "a")]
    (is (= c (seat/native! c)))
    (is (= c (seat/native! c)) "begun once")
    (is (true? (seat/whole! c)))
    (is (true? (seat/whole! c)) "asked again with no child of its own")
    (is (= "" @(:sink-err c)))))

(deftest a-build-that-did-not-is-said-before-the-program
  (let [c (ctx "/usr/bin/false" "b")]
    (is (true? (seat/whole! (seat/native! c))))
    (is (re-find #"no native code" @(:sink-err c)))))

(deftest a-program-without-a-seat-starts-no-child
  (let [c (ctx "/nowhere/vs-aot" "c")] (is (true? (seat/whole! (seat/native! c)))))
  (let [c {:pwd "/" :memo (atom {}) :env {"VS_AOT" "/nowhere/vs-aot"}}] (is (true? (seat/whole! (seat/native! c))))))

;; THE BUILD BESIDE THE LAUNCH: each build has a folder of its own under base, named by the seat's name and a number
(def base (str dir "/key"))
(defn- laid "the folder base/n with the namespaces of a seat, as the builder leaves it before the module is there" [n]
  (let [d (str base "/" n)] (fs/mkdirs (str d "/seat.vs-src/vs/seat")) (fs/write-file (str d "/seat.vs-src/vs/seat/unspelled.txt") "") d))
(defn- says "a file of the lines a builder writes" [n t] (let [f (str dir "/" n)] (fs/write-file f t) f))
(defn- with "a launch's ctx with the seat in d" [d aot]
  {:pwd "/" :memo (atom {}) :sink-err (atom "") :env {"VS_AOT" aot "VS_JAVA_ROOTS" (str d "/seat.vs-src")}})

(deftest a-builder-that-ends-in-the-middle-leaves-no-seat
  (let [base (str dir "/cut")   ;; of its own: a finished seat beside it would serve "aa" too
        d (str base "/aa-1") log (str dir "/aa.log")]
    (fs/mkdirs (str d "/seat.vs-src"))
    (is (nil? (seat/begin! ["cat" (says "half" "SEAT-SRC there\n")] (str base "/aa") d log)) "the launch goes on: the namespaces stood")
    (let [c (with d "/usr/bin/true")]
      (is (false? (seat/whole! c)) "so nothing of the launch is kept")
      (is (re-find #"were not compiled, so a use of one is an error: its builder ended before it was done" @(:sink-err c)))
      (is (false? (seat/whole! c)) "asked again the same")
      (is (= 2 (count (re-seq #"\n" @(:sink-err c)))) "said once: the reason, and the file it is in"))
    (is (not (fs/directory? d)))
    (is (fs/file? log))
    (is (nil? (seat/kept-seat base "aa" ["x"])))))

(deftest a-later-launch-builds-the-seat-a-killed-one-left-half
  (laid "bb-1")   ;; the launch itself was killed, so nobody cleared its folder
  (is (nil? (seat/kept-seat base "bb" ["x"])) "namespaces without a module are no seat")
  (let [d (laid "bb-2") log (str dir "/bb.log")]
    (fs/write-file log "SEAT KILLED TeaVM\n")
    (is (nil? (seat/begin! ["sed" "-e" (str "w " d "/seat.wasm") (says "whole" "SEAT-SRC there\nSEAT it\nSEAT-NATIVE ok\nSEAT ok\n")]
                           (str base "/bb") d log)))
    (let [c (with d "/usr/bin/false")]
      (is (true? (seat/whole! c)))
      (is (= "" @(:sink-err c)) "the builder made the native code, so none is asked for"))
    (is (= d (seat/kept-seat base "bb" ["x"])))
    (is (not (fs/file? log)))))

(deftest a-builder-that-fails-before-the-namespaces-says-why
  (let [d (laid "cc-1")]
    (is (re-find #"no such jar" (or (seat/begin! ["cat" (says "fail" "SEAT FAIL no such jar\n")] (str base "/cc") d (str dir "/cc.log")) "")))
    (is (not (fs/directory? d)))))

(deftest what-memory-is-left
  (let [left (fn [files] (seat/free-mb (fn [p] (get files p))))
        info {"/proc/meminfo" "MemTotal: 16384000 kB\nMemAvailable:    8192000 kB\n"}]
    (is (nil? (left {})) "a machine that does not say")
    (is (= 8000 (left info)))
    (is (= 3000 (left (merge info {"/proc/self/cgroup" "0::/a/b\n"
                                   "/sys/fs/cgroup/a/memory.max" "4194304000\n" "/sys/fs/cgroup/a/memory.current" "2097152000\n"
                                   "/sys/fs/cgroup/a/memory.stat" "anon 1\ninactive_file 524288000\nactive_file 524288000\n"
                                   "/sys/fs/cgroup/a/b/memory.max" "max\n" "/sys/fs/cgroup/a/b/memory.current" "5\n"})))
        "the group above has the limit; its file cache is given back")
    (is (= 1000 (left (merge info {"/proc/self/cgroup" "9:name=systemd:/\n4:memory:/x\n"
                                   "/sys/fs/cgroup/memory/x/memory.limit_in_bytes" "2097152000\n" "/sys/fs/cgroup/memory/x/memory.usage_in_bytes" "1048576000\n"
                                   "/sys/fs/cgroup/memory/x/memory.stat" "inactive_file 7\ntotal_inactive_file 0\n"})))
        "the older layout")))
