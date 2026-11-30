(ns vs.host.endive-fncache
  "The per-function compile cache our endive build (hosts/jvm/endive-patch/) takes: run.endive.compiler.FunctionCache
   over a directory, one file per entry (<root>/<first two hex digits of the key>/<key>), written to a temporary file
   and moved into place so concurrent runs never see half an entry. endive's keys cover a function's body, its
   signature, the module context it depends on and the patch version (and, for a FuncGroup class or the module's
   layout classes, the keys they are built from), so one directory serves every program and every edit; a run fills
   it with each entry it compiles.

   Writes go to one background thread so a cold compile does not wait on the disk; a JVM shutdown hook (and flush!)
   waits for them.

   Off by default (default-on?). -Dvs.endive.fncache=on uses ~/.cache/vs-hosts/endive-fn, -Dvs.endive.fncache=<dir> that
   directory, -Dvs.endive.fncache=off turns it off."
  (:import [java.nio.file Files Path StandardCopyOption]
           [java.nio.file.attribute FileAttribute]
           [java.util.concurrent ExecutorService Executors ThreadFactory TimeUnit]
           [run.endive.compiler FunctionCache]))

(set! *warn-on-reflection* true)

(def default-on?
  "whether the cache is on when -Dvs.endive.fncache is unset: off until it is a win on every case (cold, a new
   program, an edit, a module seen before) against stock endive 1.2.0"
  false)

(defn root []
  (let [p (System/getProperty "vs.endive.fncache")
        dflt (str (System/getProperty "user.home") "/.cache/vs-hosts/endive-fn")]
    (cond (= p "off") nil
          (= p "on") dflt
          (seq p) p
          default-on? dflt
          :else nil)))

(defn- path ^Path [^String root ^String key]
  (Path/of root (into-array String [(subs key 0 2) key])))

(defn- write! [^Path p ^bytes unit]
  (let [dir (.getParent p)]
    (Files/createDirectories dir (make-array FileAttribute 0))
    (let [tmp (Files/createTempFile dir ".unit" ".tmp" (make-array FileAttribute 0))]
      (Files/write tmp unit ^"[Ljava.nio.file.OpenOption;" (make-array java.nio.file.OpenOption 0))
      (Files/move tmp p ^"[Ljava.nio.file.CopyOption;"
                  (into-array java.nio.file.CopyOption [StandardCopyOption/ATOMIC_MOVE StandardCopyOption/REPLACE_EXISTING])))))

(defn- drain! [^ExecutorService ex]
  (.shutdown ex)
  (.awaitTermination ex 5 TimeUnit/MINUTES))

(defn flush!
  "waits for every write a dir-cache queued so far"
  [{:keys [^ExecutorService executor]}]
  (.get (.submit executor ^Runnable (fn []))))

(defn- new-dir-cache [root]
  (when root
    (let [stats (atom {:hits 0 :misses 0 :puts 0})
          ex (Executors/newSingleThreadExecutor
              (reify ThreadFactory
                (newThread [_ r] (doto (Thread. ^Runnable r "vs-endive-fncache-writer") (.setDaemon true)))))
          cache (reify FunctionCache
                  (get [_ key]
                    (let [p (path root key)]
                      (if (Files/isRegularFile p (make-array java.nio.file.LinkOption 0))
                        (do (swap! stats update :hits inc) (Files/readAllBytes p))
                        (do (swap! stats update :misses inc) nil))))
                  (put [_ key unit]
                    (let [p (path root key)]
                      (swap! stats update :puts inc)
                      (.execute ex ^Runnable (fn [] (try (write! p unit)
                                                         (catch Exception e
                                                           (binding [*out* *err*] (println "endive-fncache: write failed:" (.getMessage e))))))))))]
      (.addShutdownHook (Runtime/getRuntime) (Thread. ^Runnable (fn [] (drain! ex))))
      {:cache cache :stats stats :executor ex})))

(defonce ^:private caches (atom {}))

(defn dir-cache
  "the FunctionCache over root (nil when root is nil), one per root in this JVM:
   {:cache :stats (an atom {:hits :misses :puts}) :executor}"
  [root]
  (when root
    (locking caches
      (or (get @caches root)
          (let [c (new-dir-cache root)] (swap! caches assoc root c) c)))))
