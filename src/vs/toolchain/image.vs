(ns vs.toolchain.image
  "vs.toolchain.image — THE IMAGE in the language (the port of scripts/wasm-image; build-as-library item 8): the
   precompiled form (`wasmtime compile`, a .cwasm) of a landed module, kept in ONE per-host cache beside nothing in the
   tree. The law is wasm-image's header, re-encoded here and deciding nothing new:

   THE CACHE: $VS_IMAGE_CACHE, else ${XDG_CACHE_HOME:-$HOME/.cache}/vs-session/images.
   THE KEY: <module sha256>-<host>.cwasm, <host> = <wasmtime version>-<commit>-<machine> (`wasmtime --version`,
   `uname -m`), with <image>.key beside it (module, host, the image's own sha256, the engine flags). memo/<module
   stat>@<wasmtime stat> holds `<sha> <host>` — one stat away; a stat is `%d.%i.%s.%.9Y` (device, inode, size, mtime to
   the ns) of the file a symlink names.
   THE CHECK: an image is used only after (a) its key names this host, (b) its bytes hash to the key's image sha, (c)
   wasmtime deserializes it with the launcher's flags (`--invoke` of an export no module has: the only answer allowed is
   \"no func export named\"); the pass is remembered in <image>.ok as the image's stat.

   Processes (wasmtime, uname) are spawned through vs.host's proc family: run under a host that serves it
   (`vs-aot --host`). VS_IMAGE=0 turns the lookup off; WASMTIME names the wasmtime to use. A module and an image are
   read as binaries (`slurp-bytes`) and hashed in place (s/sha, the kernel's digest row)."
  (:require [clojure.string :as str]
            [vs.toolchain.session :as s]
            [vs.host :as host]))

(def flags ["-W" "threads=y" "-W" "shared-memory=y" "-W" "exceptions=y" "-W" "max-wasm-stack=67108864"])

(defn- now [] (System/currentTimeMillis))

(defn image-dir
  "the cache directory"
  []
  (or (System/getenv "VS_IMAGE_CACHE")
      (s/join (or (System/getenv "XDG_CACHE_HOME") (s/join (or (System/getenv "HOME") "") ".cache")) "vs-session/images")))

(defn- wt-name [] (or (System/getenv "WASMTIME") "wasmtime"))

(defn wasmtime-path
  "`command -v ${WASMTIME:-wasmtime}`: a name with a slash as it is, else the first PATH entry holding it; nil if none"
  []
  (let [w (wt-name)]
    (if (s/has-byte? w 47 0)
      (when (s/exists? w) w)
      (some (fn [d] (let [f (s/join (if (= d "") "." d) w)] (when (s/exists? f) f)))
            (s/split-on (or (System/getenv "PATH") "") 58)))))

(defn- lines-of [t] (s/text-lines (or t "")))

(defn host-key
  "<version>-<commit>-<machine> (`wasmtime 45.0.1 (83166ba31 2026-06-05)` -> 45.0.1-83166ba31-x86_64), nil without a
   wasmtime"
  []
  (let [r (host/proc-run [(wt-name) "--version"] {:in :null :out :capture :err :null})]
    (when (= (:exit r) 0)
      (let [w (vec (remove (fn [x] (= x "")) (mapcat (fn [l] (s/split-on l 32)) (lines-of (:out r)))))
            c (or (get w 2) "")
            c (if (s/starts? c "(") (subs c 1) c)
            m (first (lines-of (:out (host/proc-run ["uname" "-m"] {:in :null :out :capture :err :null}))))]
        (str (get w 1 "") "-" c "-" (or m ""))))))

(defn- pad9 [n] (let [x (str n)] (str (apply str (repeat (- 9 (count x)) "0")) x)))

(defn- ns-split
  "[seconds nanoseconds] of the u64 nanosecond count at byte k of st: a long division by 10^9 over its four 16-bit
   limbs, every step below 2^53 (the count itself, ~1.8e18, is not exact as one number: MEASURED 2026-11-24, the
   ninth digit read 743423488 against stat's 743423434)"
  [st k]
  (loop [j 3 q 0 r 0]
    (if (< j 0)
      [q r]
      (let [limb (+ (vs.core/rt-str-byte-at st (+ k (* 2 j))) (* 256 (vs.core/rt-str-byte-at st (+ k (* 2 j) 1))))
            cur (+ (* r 65536) limb)]
        (recur (dec j) (+ (* q 65536) (quot cur 1000000000)) (rem cur 1000000000))))))

(defn stat-key
  "`stat -L -c '%d.%i.%s.%.9Y'` of p, nil when it cannot be read"
  [p]
  (let [st (wasi/path-filestat p)]
    (when-not (number? st)
      (let [[sec nsec] (ns-split st 48)]
        (str (s/u64 st 0) "." (s/u64 st 8) "." (s/u64 st 32) "." sec "." (pad9 nsec))))))

(defn- put!
  "writes bytes to p by a temporary file and a rename"
  [p bytes]
  (let [tmp (str p "." (now))] (spit tmp bytes) (s/rename! tmp p)))

(defn- key-field [k f] (some (fn [l] (when (s/starts? l (str f " ")) (subs l (inc (count f))))) (lines-of k)))

(defn make!
  "wasm-image make: precompiles module m (sha256 sha) into the cache -> {:path <image> :image <the image's sha256>}, or
   {:error <wasmtime's stderr>}. :image is for the lookup that follows in the same process (lookup's `known`): the image
   was read whole for its key here, and a compiled program does not give a read back"
  [m sha]
  (let [c (image-dir) hk (host-key)]
    (if (nil? hk)
      {:error "IMAGE: no wasmtime"}
      (let [_ (s/mkdirs! c)
            out (s/join c (str sha "-" hk ".cwasm"))
            tmp (str out ".tmp-" (now))
            r (host/proc-run (vec (concat [(wt-name) "compile"] flags [m "-o" tmp])) {:in :null :out :capture :err :capture})]
        (if (not= (:exit r) 0)
          (do (when (s/exists? tmp) (wasi/path-unlink-file tmp)) {:error (str (:out r) (:err r))})
          (let [ish (s/sha (slurp-bytes tmp))
                k (str "module " sha "\nhost " hk "\nimage " ish "\nflags " (apply str (interpose " " flags)) "\n")
                kt (str out ".key." (now))]
            (spit kt k)
            (s/rename! tmp out)
            (s/rename! kt (str out ".key"))
            (when (s/exists? (str out ".ok")) (wasi/path-unlink-file (str out ".ok")))
            {:path out :image ish}))))))

(def ^:private noise ["at " "Stack backtrace" "Caused by" "Error: failed to run main"])

(defn- noise? [l]
  (let [t (loop [i 0] (if (and (< i (vs.core/byte-count l)) (= (vs.core/rt-str-byte-at l i) 32)) (recur (inc i)) i))
        x (vs.core/byte-subs l t)
        d (loop [j 0] (if (and (< j (vs.core/byte-count x)) (<= 48 (vs.core/rt-str-byte-at x j) 57)) (recur (inc j)) j))]
    (or (and (> d 0) (< d (vs.core/byte-count x)) (= (vs.core/rt-str-byte-at x d) 58))
        (some (fn [p] (s/starts? x p)) noise))))

(defn check
  "THE CHECK (a)(b)(c) of image i for host hk: nil when it passes, else the refusal line wasm-image prints. known: the
   image's sha256 when this process has just taken it (make!'s :image), so (b) reads the image no second time; nil
   reads it"
  ([i hk] (check i hk nil))
  ([i hk known]
  (let [k (when (s/exists? (str i ".key")) (slurp (str i ".key")))]
    (cond
      (nil? k) (str "IMAGE-REFUSED " i ": no key file")
      (not= (key-field k "host") hk) (str "IMAGE-REFUSED " i ": key names another host")
      (not= (key-field k "image") (or known (s/sha (slurp-bytes i)))) (str "IMAGE-REFUSED " i ": bytes do not hash to the key's image sha (corrupt)")
      :else
      (let [r (host/proc-run (vec (concat [(wt-name) "run" "--allow-precompiled"] flags ["--invoke" "__vs_image_check_no_such_export" i]))
                             {:in :null :out :capture :err :capture})
            e (str (:out r) (:err r))]
        (when-not (>= (or (str/index-of e "no func export named") -1) 0)
          (str "IMAGE-REFUSED " i ": wasmtime: " (or (first (remove (fn [l] (or (= l "") (noise? l))) (lines-of e))) ""))))))))

(defn lookup
  "wasm-image path: {:rc 0 :path <image>} when an image of module m stands and checks out; {:rc 1} when none does (or
   VS_IMAGE=0); {:rc 2 :why <IMAGE-REFUSED …>} when one exists and is refused. sha-of: the caller's digest of a file by
   its path (one that remembers what it has read; nil reads the module here). known: the image's sha256 when this
   process has just made it (make!'s :image; check)"
  ([m] (lookup m nil nil))
  ([m sha-of known]
  (let [c (image-dir)
        ms (stat-key m)
        wp (wasmtime-path)
        ws (when wp (stat-key wp))]
    (if (or (= (System/getenv "VS_IMAGE") "0") (not (s/dir? c)) (nil? ms) (nil? ws))
      {:rc 1}
      (let [memo (s/join c (str "memo/" ms "@" ws))
            [sha hk] (if (s/exists? memo)
                       (let [w (s/split-on (first (lines-of (slurp memo))) 32)] [(first w) (second w)])
                       [(if sha-of (sha-of m) (s/sha (slurp-bytes m))) (host-key)])
            i (when hk (s/join c (str sha "-" hk ".cwasm")))]
        (cond
          (or (nil? i) (not (s/exists? i))) {:rc 1}
          :else
          (do (when-not (s/exists? memo)
                (s/mkdirs! (s/join c "memo"))
                (put! memo (str sha " " hk "\n")))
              (let [st (stat-key i)
                    ok (str i ".ok")
                    okv (when (s/exists? ok) (first (lines-of (slurp ok))))]
                (if (= okv st)
                  {:rc 0 :path i}
                  (if-let [why (check i hk known)]
                    {:rc 2 :why why}
                    (do (put! ok (str st "\n")) {:rc 0 :path i})))))))))))
