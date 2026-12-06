(ns vs.spike.endive-serve
  "image-runner spike, JVM arm with a first answer (docs/image-runner-REPORT.md §2e): the image's session on endive,
   every core record loaded at the image's first fd_read(0) — vs-boot's read point — and the session's `ESC _vshost
   [rid,\"session\",\"delta\",<stream>,…] ESC \\` frame served at the next read as vs-embed-native.c serve_frame does
   (the stream's m<k>.wasm from the session dir, two passes, the answer JSON ahead of stdin). Leaves through the image's
   ThreadUnsafeLoadScratch + vs.load.intern (the u1 prototype, §2a); ABI §4 rows (vr-row-alloc / tbl / vr-row-record);
   form records run at load. Host wrapper only, mirroring docs/image-runner/node_records.mjs --serve.
   Endive keeps an instance's passive data segments on the Memory it initializes (ByteArrayMemory.dataSegments), so a
   record instantiated over the image's shared memory replaces the image's segments and the image's next memory.init
   reads past an empty array (the `Index 7 out of bounds for length 0` trap, §2e); the wrapper puts the image's array
   back after each record. --jit compiles with endive's MachineFactoryCompiler, its class bytes cached under --cache.
   usage: <tree-or-jar> --ses <dir> --stdin <file> [--manifest <file>] [--answer-id n] [--jit image|all] [--cache <dir>]"
  (:import [java.util.zip ZipFile]
           [java.nio ByteBuffer ByteOrder]
           [java.nio.charset StandardCharsets]
           [java.nio.file Files Path LinkOption StandardCopyOption]
           [java.security MessageDigest]
           [run.endive.wasm Parser]
           [run.endive.wasm.types FunctionImport GlobalImport MemoryImport ValType MutabilityType]
           [run.endive.runtime Instance ImportValues HostFunction ImportMemory ImportGlobal GlobalInstance
            WasmFunctionHandle ByteArrayMemory WasmException]
           [run.endive.compiler Cache MachineFactoryCompiler]
           [run.endive.wasi WasiPreview1 WasiOptions WasiExitException]))

(set! *warn-on-reflection* false)
(def T0 (System/nanoTime))
(defn- ms ([] (ms T0)) ([t0] (/ (- (System/nanoTime) t0) 1e6)))
(defn- p ^Path [^String s] (Path/of s (into-array String [])))
(defn- entries [^String src]
  (if (.isDirectory (java.io.File. src))
    (fn [^String n] (let [f (p (if (.startsWith n "/") n (str src "/" n)))] (when (Files/exists f (into-array LinkOption [])) (Files/readAllBytes f))))
    (let [z (ZipFile. src)] (fn [^String n] (if (.startsWith n "/") (Files/readAllBytes (p n)) (when-let [e (.getEntry z n)] (with-open [in (.getInputStream z e)] (.readAllBytes in))))))))
(defn- symtab [^bytes d]
  (let [seal (= "VSYMSEAL" (String. d 0 8 StandardCharsets/US_ASCII)) o (if seal 52 0)
        bb (doto (ByteBuffer/wrap d) (.order ByteOrder/LITTLE_ENDIAN))
        nrows (.getInt bb (+ o 16)) roff (.getInt bb (+ o 20)) poff (.getInt bb (+ o 32))]
    (loop [i 0 legs {} fns {}]
      (if (= i nrows) {:legs legs :fns fns}
          (let [r (+ o roff (* 24 i)) ko (.getInt bb r) kl (bit-and 0xffff (.getShort bb (+ r 4)))
                kind (aget d (+ r 6)) fi (.getInt bb (+ r 8))
                k (when (>= fi 0) (String. d (int (+ o poff ko)) (int kl) StandardCharsets/UTF_8))]
            (recur (inc i) (if (and k (= kind 5)) (assoc legs k fi) legs) (if (and k (= kind 3)) (assoc fns k fi) fns)))))))
(defn- sha [^String s] (apply str (map #(format "%02x" (bit-and % 0xff)) (.digest (MessageDigest/getInstance "SHA-256") (.getBytes s StandardCharsets/UTF_8)))))
(defn- dir-cache [^String dir stats]
  (Files/createDirectories (p dir) (make-array java.nio.file.attribute.FileAttribute 0))
  (reify Cache
    (get [_ k] (let [f (p (str dir "/" (sha k)))]
                 (if (Files/exists f (into-array LinkOption [])) (do (swap! stats update :hits inc) (Files/readAllBytes f))
                     (do (swap! stats update :misses inc) nil))))
    (putIfAbsent [_ k b] (let [f (p (str dir "/" (sha k))) t (p (str dir "/" (sha k) ".tmp"))]
                           (when-not (Files/exists f (into-array LinkOption []))
                             (Files/write t ^bytes b (make-array java.nio.file.OpenOption 0))
                             (Files/move t f (into-array StandardCopyOption [StandardCopyOption/ATOMIC_MOVE]))
                             (swap! stats update :puts inc))))))
(defn- factory [m cache] (-> (MachineFactoryCompiler/builder m) (.withCache cache) .compile))

(defn -main [& args]
  (let [[src & more] args
        opts (loop [[a b & r :as all] more m {}] (if (nil? a) m (recur r (assoc m (keyword (subs a 2)) b))))
        get (entries src)
        stats (atom {:hits 0 :misses 0 :puts 0})
        cache (when (:cache opts) (dir-cache (:cache opts) stats))
        jit (:jit opts)
        man (String. ^bytes (if (:manifest opts) (Files/readAllBytes (p (:manifest opts))) (get "META-INF/vs/image.manifest")) StandardCharsets/UTF_8)
        st (symtab (get "META-INF/vs/image.symtab"))
        mods (vec (keep-indexed (fn [ln l] (let [[pa k] (clojure.string/split l #" ")] (when k [pa k ln])))
                                (clojure.string/split-lines man)))
        t-read (ms)
        t1 (System/nanoTime)
        img-mod (Parser/parse ^bytes (get "vs/vs.image.vs.leg"))
        t-parse (ms t1)
        isec (.importSection img-mod)
        ses (:ses opts)
        wasi (-> (WasiPreview1/builder)
                 (.withOptions (-> (WasiOptions/builder)
                                   (.withArguments ["valuescript.wasm" "session" "exec" "lazy" "session.vs"])
                                   (.withDirectory "/" (p ses))
                                   (.withStdout System/out) .build)) .build)
        provided (into {} (map (fn [hf] [[(.module hf) (.name hf)] hf]) (.toHostFunctions wasi)))
        img (atom nil) X (atom nil) mem (atom nil) segs (atom nil)
        seg-field (doto (.getDeclaredField ByteArrayMemory "dataSegments") (.setAccessible true))
        tally (atom {:memory 0 :export 0 :leg-row 0 :stub 0 :leaf 0 :refused 0 :parse-refused 0 :failed 0 :rows 0 :forms 0})
        first-fail (atom nil) base0 (atom -1)
        inbuf (atom (Files/readAllBytes (p (:stdin opts))))
        pending (atom nil)
        tm (atom {})
        export (fn [nm] (.export ^Instance @img ^String nm))
        fnx (fn [k] (when-let [fi (get (:fns st) k)] (export (str "f" fi))))
        exports (delay (let [es (.exportSection img-mod)] (set (map #(.name (.getExport es (int %))) (range (.exportCount es))))))
        load-one
        (fn [key ^bytes b kind k]
          (let [t0 (System/nanoTime)
                m (try (Parser/parse b) (catch Throwable e (swap! tally update :parse-refused inc) (when-not @first-fail (reset! first-fail (str key ": " (.getMessage e)))) nil))]
            (when m
              (let [sec (.importSection m) iv (ImportValues/builder)
                    L (export "vs.load.intern")
                    S (.global (.exports ^Instance @img) "ThreadUnsafeLoadScratch")]
                (doseq [i (range (.importCount sec))]
                  (let [im (.getImport sec (int i)) mo (.module im) nm (.name im) full (str mo "." nm)
                        kk (if (= mo "c") nm full)]
                    (cond
                      (instance? MemoryImport im) (do (.addMemory iv (into-array [(ImportMemory. mo nm @mem)])) (swap! tally update :memory inc))
                      (instance? FunctionImport im)
                      (let [ft (.getType (.typeSection m) (int (.typeIndex ^FunctionImport im)))
                            xn (cond (contains? @exports kk) kk (get (:fns st) kk) (str "f" (get (:fns st) kk)) (get (:legs st) full) (str "f" (get (:legs st) full)))
                            cls (cond (and xn (contains? @exports xn)) (if (= xn kk) :export (if (get (:legs st) full) :leg-row :export)) :else :stub)
                            h (if (= cls :stub)
                                (reify WasmFunctionHandle (apply [_ _ _] (throw (RuntimeException. (str "LEG!" full)))))
                                (let [xf (export xn)] (reify WasmFunctionHandle (apply [_ _ a] (.apply xf a)))))]
                        (swap! tally update cls inc)
                        (.addFunction iv (into-array [(HostFunction. mo nm ft h)])))
                      (and (instance? GlobalImport im) (= mo "l") L S (pos? (.getValueLow S)))
                      (let [tx (.getBytes ^String nm StandardCharsets/UTF_8) at (int (.getValueLow S))]
                        (.write @mem at tx)
                        (.addGlobal iv (into-array [(ImportGlobal. mo nm (GlobalInstance. (aget ^longs (.apply L (long-array [(alength tx)])) 0) 0 ValType/I32 MutabilityType/Const))]))
                        (swap! tally update :leaf inc))
                      (instance? GlobalImport im)
                      (do (swap! tally update :refused inc)
                          (.addGlobal iv (into-array [(ImportGlobal. mo nm (GlobalInstance. 0 0 ^ValType (.type ^GlobalImport im) ^MutabilityType (.mutabilityType ^GlobalImport im)))])))
                      :else (swap! tally update :stub inc))))
                (swap! tm update :bind (fnil + 0) (ms t0))
                (let [t1 (System/nanoTime)
                      inst (try (-> (Instance/builder m) (.withImportValues (.build iv))
                                    (cond-> (and cache (= jit "all")) (.withMachineFactory (factory m cache)))
                                    (.withStart true) .build)
                                (catch Throwable e (swap! tally update :failed inc) (when-not @first-fail (reset! first-fail (str key ": " e))) nil))]
                  (.set seg-field @mem @segs)          ; the image's passive segments back (endive keeps them on the Memory)
                  (swap! tm update :instantiate (fnil + 0) (ms t1))
                  (when inst
                    (let [es (.exportSection m) ex (into {} (map (fn [i] (let [e (.getExport es (int i))] [(.name e) e])) (range (.exportCount es))))]
                      (when (and (ex "invoke.d0") (fnx "vr-row-alloc"))
                        (let [t (.table (.exports ^Instance @img) "tbl") base (quot (.size t) 4)
                              R (int (aget ^longs (.apply (fnx "vr-row-alloc") (long-array [(do (when (neg? @base0) (reset! base0 base)) @base0)])) 0))]
                          (when (>= R 0)
                            (when (< (.size t) (+ (* 4 R) 4)) (.grow t (- (+ (* 4 R) 4) (.size t)) -1 @img))
                            (doseq [j (range 4)] (when-let [e (ex (str "invoke.d" j))] (.setRef t (+ (* 4 R) j) (.index e) inst)))
                            (when-let [rr (fnx "vr-row-record")] (.apply rr (long-array [k R])))
                            (swap! tally update :rows inc))))
                      (when-let [e (ex "$entry")]
                        (when (and (not= kind 1) (not= kind 5) (zero? (count (.params (.type inst (.functionType inst (int (.index e))))))))
                          (swap! tally update :forms inc)
                          (try (swap! tm assoc :last-form (bit-and (aget ^longs (.apply (.export inst "$entry") (long-array 0)) 0) 0xffffffff))
                               (catch Throwable ex (swap! tm assoc :last-form nil) (when-not @first-fail (reset! first-fail (str key " ran-trapped: " ex))))))))))))))
        uleb (fn [^bytes b o] (loop [r 0 sh 0] (let [x (bit-and (aget b @o) 0xff)] (swap! o inc) (if (< x 128) (bit-or r (bit-shift-left x sh)) (recur (bit-or r (bit-shift-left (bit-and x 0x7f) sh)) (+ sh 7))))))
        stream (fn [path] (let [b (Files/readAllBytes (p path)) o (atom 0)]
                            (loop [tag (uleb b o) out []]
                              (if (not= tag 5) out
                                  (let [i (uleb b o) _ (uleb b o) _ (uleb b o) kind (uleb b o) _ (swap! o + (uleb b o)) nl (uleb b o)]
                                    (dotimes [_ nl] (uleb b o) (swap! o + (uleb b o)))
                                    (uleb b o)
                                    (recur (if (< @o (alength b)) (uleb b o) -1) (conj out [i kind])))))))
        serve (fn [^String json]
                (let [a (read-string (clojure.string/replace json "," " ")) rid (first a)]
                  (swap! tm assoc :last-form nil)
                  (doseq [pass [0 1] [k kind] (stream (str ses "/" (nth a 3)))
                          :when (= (or (= kind 1) (= kind 5)) (= pass 0))]
                    (load-one (str "m" k) (Files/readAllBytes (p (str ses "/m" k ".wasm"))) kind k))
                  (.getBytes (str "{\"t\":\"ans\",\"r\":" rid ",\"v\":[" (or (:last-form @tm) 0) "," (.size (.table (.exports ^Instance @img) "tbl")) "]}\n") StandardCharsets/UTF_8)))
        once (atom false) t-start (atom 0) line (StringBuilder.) frame (atom nil)
        out-byte (fn [c]
                   (if @frame
                     (do (swap! frame conj c)
                         (let [f @frame n (count f)]
                           (when (and (>= n 2) (= 0x1b (f (- n 2))) (= 0x5c (f (dec n))))
                             (let [s (String. (byte-array f) StandardCharsets/ISO_8859_1)] (reset! frame nil)
                               (if (.startsWith s "\u001b_vshost ") (reset! pending (subs s 9 (- (count s) 2))) (print s))))))
                     (cond (= c 0x1b) (reset! frame [c])
                           (= c 10) (let [s (str line)] (println s) (.setLength line 0)
                                      (when (and (.startsWith s "R ") (or (nil? (:answer-id opts)) (= (second (clojure.string/split s #" ")) (:answer-id opts))))
                                        (let [hwm (some #(when (.startsWith ^String % "VmHWM") %) (Files/readAllLines (p "/proc/self/status")))]
                                          (println (format "ENDIVE-ANSWER %s · first answer %.0f ms since launch · read %.0f · image parse %.0f · image instantiate %.0f · _start to read point %.0f · records bind %.0f · instantiate %.0f ms · jit %s · class cache %s"
                                                           s (ms) t-read t-parse (:img-inst @tm 0.0) (:init @tm 0.0) (:bind @tm 0.0) (:instantiate @tm 0.0) (or jit "off") (pr-str @stats)))
                                          (println (str "ENDIVE-BIND " (pr-str @tally) (if @first-fail (str " · first " @first-fail) "")))
                                          (println (str "ENDIVE-RSS " (clojure.string/trim (or hwm ""))))
                                          (flush) (System/exit 0))))
                           :else (.append line (char c)))))
        tid (fn [mo nm] (let [i (first (filter #(let [im (.getImport isec (int %))] (and (= (.module im) mo) (= (.name im) nm))) (range (.importCount isec))))]
                          (.getType (.typeSection img-mod) (int (.typeIndex ^FunctionImport (.getImport isec (int i)))))))
        fd-read (HostFunction. "wasi_snapshot_preview1" "fd_read" (tid "wasi_snapshot_preview1" "fd_read")
                  (reify WasmFunctionHandle
                    (apply [_ inst a]
                      (let [fd (aget ^longs a 0)]
                        (if (not= fd 0) (.apply ^WasmFunctionHandle (.handle ^HostFunction (provided ["wasi_snapshot_preview1" "fd_read"])) inst a)
                            (let [[_ iovs niov pn] (map int a)]
                              (when-not @once (reset! once true) (swap! tm assoc :init (ms @t-start))
                                (doseq [[pa k ln] mods] (load-one pa (get pa) (if (= k "form") -1 1) (+ 1000000 ln))))
                              (when-let [fr @pending] (reset! pending nil) (let [ans (serve fr) ib @inbuf] (reset! inbuf (byte-array (concat ans ib)))))
                              (let [m ^run.endive.runtime.Memory @mem
                                    n (loop [j 0 n 0] (if (or (>= j niov) (zero? (alength ^bytes @inbuf))) n
                                                          (let [pp (.readInt m (+ iovs (* 8 j))) l (.readInt m (+ iovs (* 8 j) 4)) ib ^bytes @inbuf c (min l (alength ib))]
                                                            (.write m (int pp) ib 0 (int c)) (reset! inbuf (java.util.Arrays/copyOfRange ib (int c) (alength ib))) (recur (inc j) (+ n c)))))]
                                (.writeI32 m pn n) (long-array [0]))))))))
        fd-write (HostFunction. "wasi_snapshot_preview1" "fd_write" (tid "wasi_snapshot_preview1" "fd_write")
                   (reify WasmFunctionHandle
                     (apply [_ inst a]
                       (let [fd (aget ^longs a 0)]
                         (if (not= fd 1) (.apply ^WasmFunctionHandle (.handle ^HostFunction (provided ["wasi_snapshot_preview1" "fd_write"])) inst a)
                             (let [[_ iovs niov pn] (map int a) m ^run.endive.runtime.Memory @mem
                                   n (loop [j 0 n 0] (if (>= j niov) n
                                                         (let [pp (.readInt m (+ iovs (* 8 j))) l (.readInt m (+ iovs (* 8 j) 4))]
                                                           (doseq [c (.readBytes m pp l)] (out-byte (bit-and c 0xff))) (recur (inc j) (+ n l)))))]
                               (.writeI32 m pn n) (long-array [0])))))))
        img-fns (mapv (fn [i] (let [im (.getImport isec (int i)) k [(.module im) (.name im)]]
                                (case (.name im) "fd_read" fd-read "fd_write" fd-write (provided k))))
                      (range (.importCount isec)))
        t2 (System/nanoTime)
        inst (-> (Instance/builder img-mod)
                 (.withImportValues (-> (ImportValues/builder) (.withFunctions img-fns) .build))
                 (.withMemoryFactory (reify java.util.function.Function (apply [_ l] (ByteArrayMemory. l))))
                 (cond-> (and cache (#{"image" "all"} jit)) (.withMachineFactory (factory img-mod cache)))
                 (.withStart false) .build)]
    (reset! img inst) (reset! mem (.memory inst)) (reset! segs (.get seg-field (.memory inst)))
    (swap! tm assoc :img-inst (ms t2))
    (reset! t-start (System/nanoTime))
    (try (.apply (.export inst "_start") (long-array 0))
         (catch WasiExitException e (println "ENDIVE-EXIT" (.exitCode e)))
         (catch Throwable e (println "ENDIVE-START failed:" (str e)) (doseq [f (take 12 (.getStackTrace e))] (println "  at" (str f)))))
    (println "ENDIVE-BIND" (pr-str @tally) (or @first-fail ""))
    (flush) (System/exit 3)))
