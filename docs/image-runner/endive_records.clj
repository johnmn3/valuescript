(ns vs.spike.endive-records
  "image-runner spike, JVM arm (docs/image-runner-REPORT.md §2/§8): boot an image jar's records on endive.
   A thin host wrapper mirroring vs-boot's manifest walk + bind census (src/engine/aot/vs-boot.c measure_bind,
   vs-embed-native.c read_symtab/leg_index/img_find): read META-INF/vs/caps.edn + image.manifest + image.symtab + the
   `vs` leg from the jar (a delta jar's entries win), instantiate the image on endive, then each manifest module with its
   imports bound to the image's exports by the same classes (memory · export · leg-row · stub · refused leaf).
   Spike code, not landed. usage: <image.jar> [--delta <delta.jar>] [--first-answer <ses-dir> <stdin-file>]"
  (:import [java.util.zip ZipFile]
           [java.nio ByteBuffer ByteOrder]
           [java.nio.charset StandardCharsets]
           [run.endive.wasm Parser]
           [run.endive.wasm.types FunctionImport GlobalImport MemoryImport ValType MutabilityType]
           [run.endive.runtime Instance ImportValues HostFunction ImportMemory ImportGlobal GlobalInstance
            WasmFunctionHandle ByteArrayMemory]
           [run.endive.wasi WasiPreview1 WasiOptions WasiExitException]))

(defn- ms [t0] (/ (- (System/nanoTime) t0) 1e6))
(defn- entries [^String jar]
  (if (.isDirectory (java.io.File. jar))
    ;; layout (b): a pre-extracted tree — relative path → bytes
    (let [root (java.nio.file.Path/of jar (into-array String []))]
      (with-open [s (java.nio.file.Files/walk root (into-array java.nio.file.FileVisitOption []))]
        (into {} (comp (filter #(java.nio.file.Files/isRegularFile % (into-array java.nio.file.LinkOption [])))
                       (map (fn [f] [(str (.relativize root f)) (java.nio.file.Files/readAllBytes f)])))
              (iterator-seq (.iterator s)))))
  (with-open [z (ZipFile. jar)]
    (into {} (map (fn [e] [(.getName e) (with-open [in (.getInputStream z e)] (.readAllBytes in))])
                  (enumeration-seq (.entries z)))))))

(defn- symtab
  "VSYM rows → {:legs {key fi} :fns {key fi}} (kind 5 leg rows, kind 3 defined-function rows), as read_symtab"
  [^bytes d]
  (let [n (alength d) seal (and (>= n 8) (= "VSYMSEAL" (String. d 0 8 StandardCharsets/US_ASCII)))
        o (if seal 52 0)
        bb (doto (ByteBuffer/wrap d) (.order ByteOrder/LITTLE_ENDIAN))
        nrows (.getInt bb (+ o 16)) roff (.getInt bb (+ o 20)) poff (.getInt bb (+ o 32))]
    (loop [i 0 legs {} fns {}]
      (if (= i nrows) {:legs legs :fns fns}
          (let [r (+ o roff (* 24 i)) ko (.getInt bb r) kl (bit-and 0xffff (.getShort bb (+ r 4)))
                kind (aget d (+ r 6)) fi (.getInt bb (+ r 8))
                k (when (>= fi 0) (String. d (int (+ o poff ko)) (int kl) StandardCharsets/UTF_8))]
            (recur (inc i) (if (and k (= kind 5)) (assoc legs k fi) legs) (if (and k (= kind 3)) (assoc fns k fi) fns)))))))

(defn- zero-handle [] (reify WasmFunctionHandle (apply [_ _ _] nil)))

(defn -main [& args]
  (let [[jar & more] args
        opts (loop [[a & r] more m {}]
               (cond (nil? a) m
                     (= a "--delta") (recur (rest r) (assoc m :delta (first r)))
                     (= a "--first-answer") (recur (drop 2 r) (assoc m :ses (first r) :stdin (second r)))
                     :else (recur r m)))
        T0 (System/nanoTime)
        base (entries jar)
        delta (when (:delta opts) (entries (:delta opts)))
        ents (merge base (dissoc delta "META-INF/vs/caps.edn"))
        caps (String. ^bytes (get base "META-INF/vs/caps.edn") StandardCharsets/UTF_8)
        man (String. ^bytes (get ents "META-INF/vs/image.manifest") StandardCharsets/UTF_8)
        st (symtab (get ents "META-INF/vs/image.symtab"))
        img-bytes (get ents "vs/vs.image.vs.leg")
        t-jar (ms T0)
        t1 (System/nanoTime)
        lines (vec (keep (fn [l] (let [[p k nm] (clojure.string/split l #" ")] (when nm [p k nm])))
                         (clojure.string/split-lines man)))
        mods (mapv (fn [[p k nm]] [p k nm (or (get ents p) (throw (ex-info (str "jar lacks " p) {})))]) lines)
        t-walk (ms t1)
        t2 (System/nanoTime)
        img-mod (Parser/parse ^bytes img-bytes)
        isec (.importSection img-mod)
        wasi (-> (WasiPreview1/builder)
                 (.withOptions (cond-> (WasiOptions/builder)
                                 (:ses opts) (-> (.withArguments ["vs" "session" "exec" "lazy" "session.vs"])
                                                 (.withDirectory (:ses opts) (java.nio.file.Path/of ^String (:ses opts) (into-array String [])))
                                                 (.withStdin (java.io.FileInputStream. ^String (:stdin opts)))
                                                 (.withStdout System/out))
                                 true .build))
                 .build)
        provided (into {} (map (fn [hf] [[(.module hf) (.name hf)] hf]) (.toHostFunctions wasi)))
        img-fns (mapv (fn [i] (let [im (.getImport isec (int i))] (get provided [(.module im) (.name im)])))
                      (range (.importCount isec)))
        img (-> (Instance/builder img-mod)
                (.withImportValues (-> (ImportValues/builder) (.withFunctions img-fns) .build))
                (.withMemoryFactory (reify java.util.function.Function (apply [_ l] (ByteArrayMemory. l))))
                (.withStart false) .build)
        t-img (ms t2)
        esec (.exportSection img-mod)
        exports (set (map (fn [i] (.name (.getExport esec (int i)))) (range (.exportCount esec))))
        mem (.memory img)
        tally (atom (zipmap [:memory :export :leg-row :stub :refused] (repeat 0)))
        first-ref (atom nil) parse-failed (atom 0) first-pf (atom nil) refusing (atom 0) failed (atom 0) first-fail (atom nil)
        t3 (System/nanoTime)]
    (doseq [[n [p k nm ^bytes b]] (map-indexed vector mods)
            :let [_ (when (zero? (mod n 500)) (binding [*out* *err*] (println "ENDIVE-PROGRESS" n (format "%.0f ms" (ms t3)))))
                  m (try (Parser/parse b) (catch Throwable e (swap! parse-failed inc)
                                            (when-not @first-pf (reset! first-pf (str p ": " (.getMessage e)))) nil))]
            :when m]
      (let [sec (.importSection m) ref0 (:refused @tally)
            iv (ImportValues/builder)]
        (doseq [i (range (.importCount sec))]
          (let [im (.getImport sec (int i)) full (str (.module im) "." (.name im))]
            (cond
              (instance? MemoryImport im) (do (.addMemory iv (into-array [(ImportMemory. (.module im) (.name im) mem)]))
                                              (swap! tally update :memory inc))
              (instance? FunctionImport im)
              (let [ft (.getType (.typeSection m) (int (.typeIndex ^FunctionImport im)))
                    key (if (= (.module im) "c") (.name im) full)
                    xname (cond (contains? exports key) key
                                (get (:fns st) key) (str "f" (get (:fns st) key))
                                (get (:legs st) full) (str "f" (get (:legs st) full)))
                    cls (cond (contains? exports key) :export (and xname (contains? exports xname)) (if (get (:legs st) full) :leg-row :export) :else :stub)
                    h (if (#{:export :leg-row} cls)
                        (let [xf (.export img ^String xname)] (reify WasmFunctionHandle (apply [_ _ a] (.apply xf a))))
                        (zero-handle))]
                (swap! tally update cls inc)
                (.addFunction iv (into-array [(HostFunction. (.module im) (.name im) ft h)])))
              (instance? GlobalImport im)
              (let [key (if (= (.module im) "c") (.name im) full)]
                ;; a leaf global (l.*) binds only through the image's vs.load.intern — absent (§2), so refused, zero slot
                (swap! tally update :refused inc) (when-not @first-ref (reset! first-ref full))
                (.addGlobal iv (into-array [(ImportGlobal. (.module im) (.name im)
                                                           (GlobalInstance. 0 0 ^ValType (.type ^GlobalImport im) ^MutabilityType (.mutabilityType ^GlobalImport im)))])))
              :else (swap! tally update :stub inc))))
        (when (> (:refused @tally) ref0) (swap! refusing inc))
        (try (-> (Instance/builder m) (.withImportValues (.build iv)) (.withStart false) .build)
             (catch Throwable e (swap! failed inc) (when-not @first-fail (reset! first-fail (str p ": " (.getMessage e))))))))
    (let [t-bind (ms t3)
          ans (when (:ses opts)
                (let [t4 (System/nanoTime)]
                  (try (.apply (.export img "_start") (long-array 0)) (catch WasiExitException _ nil)
                       (catch Throwable e (println "FIRST-ANSWER failed:" (str e)) (doseq [f (take 25 (.getStackTrace e))] (println "  at" (str f)))))
                  (ms t4)))
          hwm (some #(when (.startsWith ^String % "VmHWM") %) (java.nio.file.Files/readAllLines (java.nio.file.Path/of "/proc/self/status" (into-array String []))))]
      (println (format "ENDIVE-RECORDS jar read %.0f ms · manifest walk %d modules %.0f ms · image parse+instantiate %.0f ms · records parse+bind+instantiate %.0f ms · total %.0f ms%s"
                       t-jar (count mods) t-walk t-img t-bind (ms T0) (if ans (format " · _start %.0f ms" ans) "")))
      (println (str "ENDIVE-BIND " (pr-str @tally) " · modules with a refused import " @refusing " · parse refused " @parse-failed (if @first-pf (str " (first " @first-pf ")") "") " · instantiate failed " @failed
                    (if @first-fail (str " (first " @first-fail ")") "") " · first refusal " @first-ref))
      (println (str "ENDIVE-RSS " (clojure.string/trim (or hwm "")) " · delta " (boolean (:delta opts)) " · caps " (count caps) " B"))
      (shutdown-agents) (System/exit 0))))
