(ns vs.host.endive-fncache
  "The function compile cache our endive build (hosts/jvm/endive-patch/) takes: run.endive.compiler.FunctionCache over
   a directory, one deflated file per entry (<root>/<first two characters of the key>/<key>), written to a temporary
   file and moved into place so concurrent runs never see half an entry. endive's entries are a record per FuncGroup
   class (its bytes and its functions' keys: body, signature, the module context it depends on, the patch version), a
   pointer per group position to the last record compiled there, a layout bundle (the classes without function bodies)
   and a manifest per module digest, so one directory serves every program and every edit.

   Writes, and the work endive defers to after a compile (keys, records), run on one background thread; a JVM
   shutdown hook (and flush!) waits for them. The directory is kept under -Dvs.endive.fncache.max-mb (default 64):
   when over, the least recently used entries go until it is under 80% of that.

   Off by default (default-on?). -Dvs.endive.fncache=on uses ~/.cache/vs-hosts/endive-fn, -Dvs.endive.fncache=<dir> that
   directory, -Dvs.endive.fncache=off turns it off."
  (:import [java.io ByteArrayOutputStream]
           [java.nio.file Files LinkOption Path StandardCopyOption]
           [java.nio.file.attribute FileAttribute FileTime]
           [java.util.concurrent ExecutorService ThreadFactory ThreadPoolExecutor TimeUnit LinkedBlockingQueue]
           [java.util.zip Deflater DeflaterOutputStream InflaterInputStream]
           [run.endive.compiler FunctionCache]))

(set! *warn-on-reflection* true)

(def default-on?
  "whether the cache is on when -Dvs.endive.fncache is unset. Off (coordinator, Nov 30 2026 7:53 PM ET) until a cold
   compile with the cache on is within 5% of one with it off at n=9 (fncache.5: 1765 vs 1587 ms, +11%;
   receipts/track-a/cold/endive-fncache-v5.txt)."
  false)

(defn root []
  (let [p (System/getProperty "vs.endive.fncache")
        dflt (str (System/getProperty "user.home") "/.cache/vs-hosts/endive-fn")]
    (cond (= p "off") nil
          (= p "on") dflt
          (seq p) p
          default-on? dflt
          :else nil)))

(defn- max-bytes []
  (* 1024 1024 (or (some-> (System/getProperty "vs.endive.fncache.max-mb") parse-long) 64)))

(defn- path ^Path [^String root ^String key]
  (Path/of root (into-array String [(subs key 0 2) key])))

(def ^:private no-links (make-array LinkOption 0))

(defn- deflate ^bytes [^bytes b]
  (let [out (ByteArrayOutputStream. (quot (alength b) 3))]
    (with-open [d (DeflaterOutputStream. out (Deflater. 1))] (.write d b))
    (.toByteArray out)))

(defn- inflate ^bytes [^bytes b]
  (with-open [i (InflaterInputStream. (java.io.ByteArrayInputStream. b))] (.readAllBytes i)))

(defn- write! [^Path p ^bytes entry]
  (let [dir (.getParent p)]
    (Files/createDirectories dir (make-array FileAttribute 0))
    (let [tmp (Files/createTempFile dir ".entry" ".tmp" (make-array FileAttribute 0))]
      (Files/write tmp (deflate entry) ^"[Ljava.nio.file.OpenOption;" (make-array java.nio.file.OpenOption 0))
      (Files/move tmp p ^"[Ljava.nio.file.CopyOption;"
                  (into-array java.nio.file.CopyOption [StandardCopyOption/ATOMIC_MOVE StandardCopyOption/REPLACE_EXISTING])))))

(defn prune!
  "deletes the least recently used entries under root until it is under 80% of max (when it is over max)"
  [^String root max]
  (let [r (Path/of root (make-array String 0))]
    (when (Files/isDirectory r no-links)
      (let [files (with-open [s (Files/walk r (make-array java.nio.file.FileVisitOption 0))]
                    (->> (.toArray s) (filter #(Files/isRegularFile ^Path % no-links))
                         (mapv (fn [^Path p] [p (Files/size p) (.toMillis (Files/getLastModifiedTime p no-links))]))))
            total (reduce + 0 (map second files))]
        (when (> total max)
          (loop [[[^Path p size] & more] (sort-by #(nth % 2) files) total total]
            (when (and p (> total (* 0.8 max)))
              (Files/deleteIfExists p)
              (recur more (- total size)))))))))

(defn- drain! [^ExecutorService ex]
  (.shutdown ex)
  (.awaitTermination ex 5 TimeUnit/MINUTES))

(defn flush!
  "waits for every write and deferred task a dir-cache queued so far (and the writes those queued)"
  [{:keys [^ThreadPoolExecutor executor]}]
  (loop []
    (let [before (.getCompletedTaskCount executor)]
      (.get (.submit executor ^Runnable (fn [])))
      (when (> (- (.getCompletedTaskCount executor) before) 1)
        (recur)))))

(defn- logged ^Runnable [f]
  (fn [] (try (f) (catch Throwable e (binding [*out* *err*] (println "endive-fncache:" (str e)))))))

(defn- new-dir-cache [root]
  (let [stats (atom {:hits 0 :misses 0 :puts 0})
        ex (ThreadPoolExecutor. 1 1 0 TimeUnit/MILLISECONDS (LinkedBlockingQueue.)
                                (reify ThreadFactory
                                  (newThread [_ r] (doto (Thread. ^Runnable r "vs-endive-fncache-writer") (.setDaemon true)))))
        cache (reify FunctionCache
                (get [_ key]
                  (let [p (path root key)]
                    (if-let [b (try (Files/readAllBytes p) (catch java.io.IOException _ nil))]
                      (do (swap! stats update :hits inc)
                          (.execute ex (logged #(Files/setLastModifiedTime p (FileTime/fromMillis (System/currentTimeMillis)))))
                          (inflate b))
                      (do (swap! stats update :misses inc) nil))))
                (put [_ key entry]
                  (let [p (path root key)]
                    (swap! stats update :puts inc)
                    (.execute ex (logged #(write! p entry)))))
                (defer [_ task]
                  (.execute ex (logged #(.run ^Runnable task)))))]
    (.execute ex (logged #(prune! root (max-bytes))))
    (.addShutdownHook (Runtime/getRuntime) (Thread. ^Runnable (fn [] (drain! ex))))
    {:cache cache :stats stats :executor ex}))

(defonce ^:private caches (atom {}))

(defn dir-cache
  "the FunctionCache over root (nil when root is nil), one per root in this JVM:
   {:cache :stats (an atom {:hits :misses :puts}) :executor}"
  [root]
  (when root
    (locking caches
      (or (get @caches root)
          (let [c (new-dir-cache root)] (swap! caches assoc root c) c)))))
