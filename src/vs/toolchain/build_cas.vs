(ns vs.toolchain.build-cas
  "vs.toolchain.build-cas — the build's content-addressed store, tiers 1-3 (Bazel build-out W2-A, IMPL-PLAN §3.3).

   A blob is stored under its digest: the sha256 of its bytes, 64 lowercase hex digits (vs.toolchain.sha256/hex, the
   kernel's digest). An action's result is a MANIFEST stored under its action key (a digest, computed upstream by the
   key layer — W1-B's build_keys); the manifest names the action's unit (:ns, the default; :record for kernel/hot
   forms only; :lib for cold vendored subtrees), its exit code, its log blob and each output's digest and size.

   Tier 1 is in memory (one process). Tier 2 is a directory on disk that sits BESIDE the existing caches
   (~/.cache/vs-session, cohost's aot cache) and never shares a path with them (DP-2): default root
   $HOME/.cache/vs-build-cas, or VS_BUILD_CAS. Tier 3 is a client STUB that reads a local directory laid out as tier 2
   as a fake remote — read-only, no networking (the real remote is Wave 5).

   TIER-2 LAYOUT (one version line, then fan-out by the first two hex digits):
     <root>/VERSION                   `vs-build-cas 1`
     <root>/cas/<d0d1>/<digest>       a blob's bytes
     <root>/cas/<d0d1>/<digest>.ok    its marker: `vs-build-cas 1 <digest> <size>`
     <root>/ac/<k0k1>/<key>           an action's manifest (text, below)
     <root>/ac/<k0k1>/<key>.ok        its marker: `vs-build-cas 1 <sha256 of the manifest bytes> <size>`
     <root>/log/actions.log           the action log: one appended line per published manifest
     <root>/tmp/                      staging for temp+rename
     <root>/lock/                     the build lock while held (an atomic mkdir)

   PUBLISH DISCIPLINE (cohost aot.cljc's): an entry is written to a temp file under <root>/tmp and renamed into place,
   then its marker is written the same way; an entry without its marker is a miss (an interrupted publish), never a
   hit. Publishing holds the build lock. READ DISCIPLINE: every get re-digests the bytes it read and REFUSES an entry
   whose bytes no longer match its digest (ex-info {:cas/error :corrupt}) — in every tier, the in-memory one included.

   MANIFEST (byte-stable: outputs sorted by name; names carry no space, newline or tab):
     vs-build-cas-manifest 1
     key <key>
     unit <ns|record|lib>
     exit <n>
     log <digest> <size>              (when the action logged)
     out <name> <digest> <size>       (one per output)" {:vs/lang true}
  (:require [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as h]))

(def version-line "vs-build-cas 1")
(def manifest-head "vs-build-cas-manifest 1")

(defn cat* [& parts] (b/join-bytes parts))

(defn refuse "throws ex-info msg with {:cas/error kind} merged into data" [kind msg data]
  (throw (ex-info msg (assoc data :cas/error kind))))

;; ── digests and units ───────────────────────────────────────────────────────────────────────────────────────────

(defn bytes-of "a binary's bytes as a byte string; a byte string as it is" [x]
  (if (binary? x) (vs.core/rt-bin-str x) x))

(defn digest "the sha256 of x's bytes (a byte string or a binary), lowercase hex" [x] (h/hex (bytes-of x)))

(defn- hex-char? [c] (or (and (>= c 48) (<= c 57)) (and (>= c 97) (<= c 102))))

(defn digest? "true when d is 64 lowercase hex digits" [d]
  (and (string? d) (= 64 (count d))
       (loop [i 0] (cond (= i 64) true (hex-char? (.charCodeAt d i)) (recur (inc i)) :else false))))

(defn- need-digest [d what]
  (when-not (digest? d) (refuse :bad-digest (str "build-cas: " what " is not a sha256 hex digest") {:value d})))

(def units #{:ns :record :lib})

(defn unit-of "the action's unit: :ns when absent; :record or :lib when named; anything else refused" [u]
  (let [u (if (nil? u) :ns u)]
    (if (contains? units u) u (refuse :bad-unit (str "build-cas: unknown unit " (pr-str u)) {:unit u}))))

;; ── the file system (one wasi arm each; a failure is the errno as a number) ────────────────────────────────────

(defn read-file "the file's bytes, or nil" [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))
(defn- stat-type [p] (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))
(defn exists? [p] (some? (stat-type p)))
(defn dir? [p] (= 3 (stat-type p)))

(defn mkdirs! [p]
  (when-not (dir? p)
    (let [i (loop [i (dec (count p))] (cond (<= i 0) 0 (= (.charCodeAt p i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (subs p 0 i)))
      (wasi/path-create-directory p))))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn list-dir "the names in directory p (without . and ..), or nil" [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil acc)
        (let [n (count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl) (if (or (= nm ".") (= nm "..")) acc (conj acc nm)) (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) acc (recur c acc)))))))

(def ^:private nonce (atom 0))

(defn- tmp-path [root nm]
  (cat* root "/tmp/" nm "." (str (System/currentTimeMillis)) "." (str (swap! nonce inc)) "." (str (rand-int 1000000000)) ".tmp"))

(defn publish!
  "writes bytes s at path p atomically: a temp file under <root>/tmp, then a rename onto p; nil, or refuses :io"
  [root p nm s]
  (let [t (tmp-path root nm)
        e (wasi/path-write t s 0)]
    (when-not (= e 0) (refuse :io (cat* "build-cas: cannot write " t " (errno " (str e) ")") {:path t :errno e}))
    (let [e (wasi/path-rename t p)]
      (when-not (= e 0)
        (wasi/path-unlink-file t)
        (refuse :io (cat* "build-cas: cannot rename onto " p " (errno " (str e) ")") {:path p :errno e})))
    nil))

;; ── the build lock (an atomic mkdir of <root>/lock) ─────────────────────────────────────────────────────────────

(def lock-tries 200)   ;; × 25 ms: a holder gets 5 s before a waiter refuses

(defn lock!
  "takes <root>/lock (mkdir is atomic: errno 20 while another holds it), retrying every 25 ms up to tries times; true,
   or refuses :locked"
  ([root] (lock! root lock-tries))
  ([root tries]
   (let [p (cat* root "/lock")]
     (loop [k 0]
       (let [e (wasi/path-create-directory p)]
         (cond (= e 0) true
               (>= k tries) (refuse :locked (cat* "build-cas: lock held: " p) {:path p :errno e})
               :else (do (Thread/sleep 25) (recur (inc k)))))))))

(defn unlock! [root] (wasi/path-remove-directory (cat* root "/lock")) nil)

(defn with-lock "calls (f) holding root's build lock; f's value" [root f]
  (lock! root)
  (try (f) (finally (unlock! root))))

;; ── markers ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn marker-text [d size] (cat* version-line " " d " " (str size) "\n"))

(defn- read-marker "[digest size] of the marker at p, nil when absent; a malformed marker refuses :corrupt" [p]
  (let [t (read-file p)]
    (when-not (nil? t)
      (let [n (count t)
            ok (and (> n 81) (= (subs t 0 15) (cat* version-line " ")) (= (.charCodeAt t (dec n)) 10)
                    (= (.charCodeAt t 79) 32))
            d (when ok (subs t 15 79))
            sz (when ok (parse-long (subs t 80 (dec n))))]
        (if (and ok (digest? d) (some? sz)) [d sz] (refuse :corrupt (cat* "build-cas: malformed marker " p) {:path p}))))))

;; ── tiers ───────────────────────────────────────────────────────────────────────────────────────────────────────

(defn mem-tier "tier 1: an in-memory store (one process)" []
  {:tier 1 :blobs (atom {}) :acs (atom {})})

(defn default-root []
  (or (System/getenv "VS_BUILD_CAS") (cat* (or (System/getenv "HOME") "") "/.cache/vs-build-cas")))

(defn disk-tier "tier 2: the disk store at root (created with its layout when absent); refuses a root whose VERSION
   is another store's"
  ([] (disk-tier (default-root)))
  ([root]
   (mkdirs! (cat* root "/cas")) (mkdirs! (cat* root "/ac")) (mkdirs! (cat* root "/tmp")) (mkdirs! (cat* root "/log"))
   (let [vp (cat* root "/VERSION") v (read-file vp)]
     (cond (nil? v) (publish! root vp "VERSION" (cat* version-line "\n"))
           (not (= v (cat* version-line "\n"))) (refuse :bad-root (cat* "build-cas: " root " is not a vs-build-cas 1 store") {:root root})))
   {:tier 2 :root root}))

(defn remote-stub "tier 3: a fake remote — a local directory in tier 2's layout, read only, no networking" [dir]
  {:tier 3 :root dir :read-only true})

(defn- fan [root kind d] (cat* root "/" kind "/" (subs d 0 2)))
(defn blob-path [t d] (cat* (fan (:root t) "cas" d) "/" d))
(defn ac-path [t k] (cat* (fan (:root t) "ac" k) "/" k))

(defn- verified "s when its digest is d (and its size sz when given), else refuses :corrupt" [s d sz where]
  (let [got (digest s)]
    (when-not (= got d)
      (refuse :corrupt (cat* "build-cas: corrupt entry " d " in " where ": its bytes digest to " got)
              {:digest d :actual got :where where}))
    (when (and (some? sz) (not (= sz (count s))))
      (refuse :corrupt (cat* "build-cas: corrupt entry " d " in " where ": size " (str (count s)) " not " (str sz))
              {:digest d :where where}))
    s))

(defn- file-get "the verified bytes at path p under marker p.ok (key k names the entry); nil on a miss" [p k where]
  (let [m (read-marker (cat* p ".ok"))]
    (when-not (nil? m)
      (let [s (read-file p)]
        (when (nil? s) (refuse :corrupt (cat* "build-cas: marker without entry " p) {:path p}))
        (verified s (first m) (second m) where)))))

(defn- file-put! "publishes s at p, then its marker; holds the lock" [root p nm s]
  (with-lock root
    (fn []
      (mkdirs! (subs p 0 (- (count p) (inc (count nm)))))
      (publish! root p nm s)
      (publish! root (cat* p ".ok") (cat* nm ".ok") (marker-text (digest s) (count s))))))

(defn put!
  "stores x's bytes in tier t under their digest; the digest. An entry already published (its marker present) is not
   rewritten. Tier 3 refuses :read-only."
  [t x]
  (let [s (bytes-of x) d (digest s)]
    (case (:tier t)
      1 (do (swap! (:blobs t) assoc d s) d)
      2 (let [p (blob-path t d)
              ok (try (some? (file-get p d "tier 2")) (catch Exception e false))]
          ;; a published, verified entry is not rewritten; a missing or corrupt one is (re)published
          (when-not ok (file-put! (:root t) p d s))
          d)
      3 (refuse :read-only "build-cas: the tier-3 stub is read only" {}))))

(defn get-blob
  "the bytes stored under digest d in tier t, nil on a miss; an entry whose bytes no longer digest to d is REFUSED
   (ex-info {:cas/error :corrupt})"
  [t d]
  (need-digest d "the blob digest")
  (case (:tier t)
    1 (let [s (get @(:blobs t) d)] (when-not (nil? s) (verified s d nil "tier 1")))
    (2 3) (file-get (blob-path t d) d (str "tier " (:tier t)))))

(defn has? "true when tier t holds a verified blob d" [t d] (some? (get-blob t d)))

(defn blob-digests "the digests published in a disk tier (marker present), sorted" [t]
  (b/sort-strings
   (vec (mapcat (fn [f] (let [ns (or (list-dir (cat* (:root t) "/cas/" f)) [])]
                          (keep (fn [n] (when (and (= 67 (count n)) (= (subs n 64 67) ".ok")) (subs n 0 64))) ns)))
                (or (list-dir (cat* (:root t) "/cas")) [])))))

;; ── manifests ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn- clean-name [nm]
  (when (or (= 0 (count nm))
            (loop [n (count nm) i 0] (cond (= i n) false
                              (contains? #{32 10 9 13} (.charCodeAt nm i)) true
                              :else (recur n (inc i)))))
    (refuse :bad-name (cat* "build-cas: output name must be non-empty with no space, tab or newline: " nm) {:name nm}))
  nm)

(defn manifest-text
  "the manifest's byte-stable text. m: {:key k :unit u :exit n :log [digest size]? :outputs {name [digest size]}}"
  [m]
  (need-digest (:key m) "the action key")
  (let [u (unit-of (:unit m))
        outs (:outputs m)
        names (b/sort-strings (vec (map clean-name (keys outs))))]
    (cat* manifest-head "\n"
          "key " (:key m) "\n"
          "unit " (name u) "\n"
          "exit " (str (or (:exit m) 0)) "\n"
          (if-let [[d sz] (:log m)] (do (need-digest d "the log digest") (cat* "log " d " " (str sz) "\n")) "")
          (b/join-bytes (map (fn [nm] (let [[d sz] (get outs nm)]
                                        (need-digest d (cat* "output " nm))
                                        (cat* "out " nm " " d " " (str sz) "\n")))
                             names)))))

(defn- split-sp [l] (loop [n (count l) st 0 i 0 out []]
                      (cond (= i n) (conj out (subs l st i))
                            (= (.charCodeAt l i) 32) (recur n (inc i) (inc i) (conj out (subs l st i)))
                            :else (recur n st (inc i) out))))

(defn- split-nl [s] (loop [n (count s) st 0 i 0 out []]
                      (cond (= i n) (if (< st i) (conj out (subs s st i)) out)
                            (= (.charCodeAt s i) 10) (recur n (inc i) (inc i) (conj out (subs s st i)))
                            :else (recur n st (inc i) out))))

(defn parse-manifest "the manifest map of its text; malformed text refuses :corrupt" [s]
  (let [ls (split-nl s)
        bad (fn [why] (refuse :corrupt (str "build-cas: malformed manifest: " why) {}))]
    (when-not (= (first ls) manifest-head) (bad "head"))
    (reduce (fn [m l]
              (let [f (split-sp l)]
                (case (first f)
                  "key" (assoc m :key (second f))
                  "unit" (assoc m :unit (unit-of (keyword (second f))))
                  "exit" (assoc m :exit (parse-long (second f)))
                  "log" (assoc m :log [(nth f 1) (parse-long (nth f 2))])
                  "out" (assoc-in m [:outputs (nth f 1)] [(nth f 2) (parse-long (nth f 3))])
                  (bad (str "line " l)))))
            {:outputs {}} (rest ls))))

(defn log-line [k u exit md] (cat* (str (System/currentTimeMillis)) " " k " " (name u) " " (str exit) " " md "\n"))

(defn put-manifest!
  "publishes manifest m under its action key in tier t, and appends its line to the action log (disk tiers); the
   manifest text's digest"
  [t m]
  (let [s (manifest-text m) k (:key m) md (digest s)]
    (case (:tier t)
      1 (do (swap! (:acs t) assoc k s) md)
      2 (do (file-put! (:root t) (ac-path t k) k s)
            (let [e (wasi/path-write (cat* (:root t) "/log/actions.log") (log-line k (unit-of (:unit m)) (or (:exit m) 0) md) 1)]
              (when-not (= e 0) (refuse :io (str "build-cas: cannot append the action log (errno " e ")") {:errno e})))
            md)
      3 (refuse :read-only "build-cas: the tier-3 stub is read only" {}))))

(defn get-manifest
  "the manifest stored under action key k in tier t, parsed; nil on a miss; corrupt bytes refused. The tier-1 copy is
   held with its digest so corruption there is caught as well"
  [t k]
  (need-digest k "the action key")
  (let [s (case (:tier t)
            1 (get @(:acs t) k)
            (2 3) (file-get (ac-path t k) k (str "tier " (:tier t) " ac")))]
    (when-not (nil? s)
      (let [m (parse-manifest s)]
        (when-not (= (:key m) k) (refuse :corrupt (cat* "build-cas: manifest under " k " names key " (str (:key m))) {:key k}))
        m))))

(defn action-log "the disk tier's action-log lines, oldest first" [t]
  (split-nl (or (read-file (cat* (:root t) "/log/actions.log")) "")))

(defn record-action!
  "stores an action's result in tier t: each output's bytes and the log's bytes as blobs, then the manifest. outputs is
   {name bytes}; the manifest map"
  [t k unit exit log-bytes outputs]
  (let [outs (into {} (map (fn [[nm s]] [nm [(put! t s) (count (bytes-of s))]]) outputs))
        m (cond-> {:key k :unit (unit-of unit) :exit exit :outputs outs}
            (some? log-bytes) (assoc :log [(put! t log-bytes) (count (bytes-of log-bytes))]))]
    (put-manifest! t m)
    m))

;; ── the tier stack: 1 → 2 → 3, a hit promoted into the writable tiers before it ───────────────────────────────

(defn stack "the tiers in lookup order, with the refusals seen" [tiers] {:tiers tiers :refused (atom [])})

(defn stack-get
  "the verified bytes of d from the first tier that holds them, promoted into each writable tier before it; a corrupt
   entry in a tier is refused (noted in :refused as [tier digest]) and the lookup goes on to the next tier; nil on a miss"
  [st d]
  (loop [ts (:tiers st) seen []]
    (if (empty? ts)
      nil
      (let [t (first ts)
            s (try (get-blob t d)
                   (catch Exception e
                     (if (= :corrupt (:cas/error (ex-data e)))
                       (do (swap! (:refused st) conj [(:tier t) d]) nil)
                       (throw e))))]
        (if (nil? s)
          (recur (rest ts) (conj seen t))
          (do (doseq [w seen] (when-not (:read-only w)
                                (if (= 1 (:tier w))
                                  (swap! (:blobs w) assoc d s)
                                  (file-put! (:root w) (blob-path w d) d s))))
              s))))))
