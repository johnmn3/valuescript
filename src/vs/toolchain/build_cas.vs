(ns vs.toolchain.build-cas
  "vs.toolchain.build-cas — the build's content-addressed store, tiers 1-3 (Bazel build-out W2-A, IMPL-PLAN §3.3).

   KEYS AND DIGESTS ARE vs.toolchain.build-keys' (W1-B): a blob is stored under bk/bytes-digest of its bytes (sha256,
   64 lowercase hex — the one digest type of the build); an action's result is stored under bk/action-key of its
   §3.3 action map {:rule :tool :cmd :env :inputs :sister :unit :grant}; every map this store writes is
   bk/canonical-edn, the one serialization. digest? is that type's shape (what bk's digests are), checked at the door.

   A result MANIFEST is the canonical EDN of
     {:key <action key> :action <the action, as keyed> :unit <:ns|:record|:lib> :exit <int>
      :log {:digest :size}? :outputs {<name> {:digest :size}}}
   (§3.3: output digests, log digest, exit). Its unit is the action's unit kind — (:unit (:unit action)) for the
   W1-B unit map, or a bare keyword — :ns when absent (the granularity ruling: :ns default; :record kernel/hot only;
   :lib cold vendored subtrees). A manifest read back must be canonical (re-encoding equals its bytes), must sit
   under its own :key, and its :action must re-key (bk/action-key) to that key — else it is refused :corrupt.

   Tier 1 is in memory (one process). Tier 2 is a directory on disk that sits BESIDE the existing caches
   (~/.cache/vs-session, cohost's ~/.cache/cohost/aot) and never shares a path with them (DP-2): default root
   $HOME/.cache/vs-build (IMPL-PLAN §3.3), or VS_BUILD_CAS. Tier 3 is a client STUB: a local directory in tier 2's
   layout read as a fake remote, one subdirectory per §3.3 trust-tier instance (team/main, team/fetch, team/local)
   — read only, no networking (the real remote and grant-tier promotion are Wave 5).

   TIER-2 LAYOUT (IMPL-PLAN §3.3: `cas/<sha256>` + `ac/<action-key>`; the markers beside each entry):
     <root>/VERSION                   `vs-build-cas 1`
     <root>/cas/<digest>              a blob's bytes
     <root>/cas/<digest>.ok           its marker: `vs-build-cas 1 <digest> <size>`
     <root>/ac/<key>                  an action's manifest (canonical EDN)
     <root>/ac/<key>.ok               its marker: `vs-build-cas 1 <digest of the manifest bytes> <size>`
     <root>/log/actions.log           the action log: one canonical-EDN line per published manifest
     <root>/tmp/                      staging for temp+rename
     <root>/lock/                     the build lock while held (an atomic mkdir)

   PUBLISH DISCIPLINE (cohost aot.cljc's ensure!): an entry is written to a temp file under <root>/tmp and renamed
   into place, then its marker the same way; an entry without its marker is a miss (an interrupted publish), never
   a hit. Publishing holds the build lock; a lock older than the stale bound (aot.cljc's :lock-timeout-ms, 30 min) is
   treated as abandoned and broken. READ DISCIPLINE: every get re-digests the bytes it read and REFUSES an entry whose
   bytes no longer match its digest (ex-info {:cas/error :corrupt}) — in every tier, the in-memory one included."
  (:require [clojure.string :as cstr]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-keys :as bk]))

(def version-line "vs-build-cas 1")

(defn cat* [& parts] (b/join-bytes parts))

(defn refuse "throws ex-info msg with {:cas/error kind} merged into data" [kind msg data]
  (throw (ex-info msg (assoc data :cas/error kind))))

;; ── digests and units (build-keys' types) ───────────────────────────────────────────────────────────────────────

(defn bytes-of "a binary's bytes as a byte string; a byte string as it is" [x]
  (if (binary? x) (vs.core/rt-bin-str x) x))

(defn digest "bk/bytes-digest of x's bytes (a byte string or a binary): sha256, lowercase hex" [x]
  (bk/bytes-digest (bytes-of x)))

(defn- hex-char? [c] (or (and (>= c 48) (<= c 57)) (and (>= c 97) (<= c 102))))

(defn digest? "true when d has the shape of a build-keys digest: 64 lowercase hex digits" [d]
  (and (string? d) (= 64 (count d))
       (loop [i 0] (cond (= i 64) true (hex-char? (.charCodeAt d i)) (recur (inc i)) :else false))))

(defn- need-digest [d what]
  (when-not (digest? d) (refuse :bad-digest (str "build-cas: " what " is not a build-keys digest") {:value d})))

(def units #{:ns :record :lib})

(defn unit-of "a unit kind: :ns when absent; :record or :lib when named; anything else refused" [u]
  (let [u (if (nil? u) :ns u)]
    (if (contains? units u) u (refuse :bad-unit (str "build-cas: unknown unit " (pr-str u)) {:unit u}))))

(defn action-unit "the unit kind of a §3.3 action: its :unit's :unit (the W1-B unit map), or :unit itself" [action]
  (let [u (:unit action)] (unit-of (if (map? u) (:unit u) u))))

(defn keyed-action
  "the action exactly as bk/action-key reads it (cmd a vector, env a map, inputs sorted) — what a manifest stores, so
   bk/action-key of the stored action is the key"
  [{:keys [rule tool cmd env inputs sister unit grant]}]
  {:rule rule :tool {:id (:id tool) :digest (:digest tool)} :cmd (vec cmd) :env (into {} env)
   :inputs (vec (sort inputs)) :sister sister :unit unit :grant grant})

;; ── a reader for canonical EDN (the subset bk/canonical-edn writes; no macro image, no eval) ───────────────────

(defn- ws? [c] (or (= c 32) (= c 10) (= c 9) (= c 13) (= c 44)))
(defn- delim? [c] (or (ws? c) (= c 93) (= c 125) (= c 41)))

(defn- hex-val [c] (cond (<= 48 c 57) (- c 48) (<= 97 c 102) (- c 87) (<= 65 c 70) (- c 55)
                         :else (refuse :corrupt "build-cas: bad \\u escape" {})))

(defn- read-at
  "[value next-index] of the canonical-EDN form at i of s"
  [s i n]
  (let [i (loop [i i] (if (and (< i n) (ws? (.charCodeAt s i))) (recur (inc i)) i))]
    (when (>= i n) (refuse :corrupt "build-cas: canonical EDN ends early" {}))
    (let [c (.charCodeAt s i)]
      (cond
        (= c 34)   ;; a string
        (loop [j (inc i) st (inc i) parts []]
          (when (>= j n) (refuse :corrupt "build-cas: unterminated string" {}))
          (let [d (.charCodeAt s j)]
            (cond (= d 34) [(if (empty? parts) (vs.core/byte-subs s st j) (cstr/join (conj parts (vs.core/byte-subs s st j)))) (inc j)]
                  (= d 92) (let [e (.charCodeAt s (inc j)) p (conj parts (vs.core/byte-subs s st j))]
                             (case e
                               34 (recur (+ j 2) (+ j 2) (conj p "\""))
                               92 (recur (+ j 2) (+ j 2) (conj p "\\"))
                               110 (recur (+ j 2) (+ j 2) (conj p "\n"))
                               114 (recur (+ j 2) (+ j 2) (conj p "\r"))
                               116 (recur (+ j 2) (+ j 2) (conj p "\t"))
                               117 (let [v (reduce (fn [a k] (+ (* a 16) (hex-val (.charCodeAt s (+ j 2 k))))) 0 (range 4))]
                                     (recur (+ j 6) (+ j 6) (conj p (str (char v)))))
                               (refuse :corrupt "build-cas: bad string escape" {})))
                  :else (recur (inc j) st parts))))
        (or (= c 91) (= c 123) (and (= c 35) (< (inc i) n) (= (.charCodeAt s (inc i)) 123)))
        (let [close (if (= c 91) 93 125)
              start (if (= c 35) (+ i 2) (inc i))
              [xs j] (loop [j start xs []]
                       (let [j (loop [j j] (if (and (< j n) (ws? (.charCodeAt s j))) (recur (inc j)) j))]
                         (cond (>= j n) (refuse :corrupt "build-cas: unterminated collection" {})
                               (= (.charCodeAt s j) close) [xs (inc j)]
                               :else (let [[v k] (read-at s j n)] (recur k (conj xs v))))))]
          (cond (= c 91) [xs j]
                (= c 35) [(set xs) j]
                :else (do (when (odd? (count xs)) (refuse :corrupt "build-cas: odd map" {}))
                          [(into {} (map vec (partition 2 xs))) j])))
        :else   ;; a token: nil, true, false, an integer, a keyword, a symbol
        (let [j (loop [j i] (if (and (< j n) (not (delim? (.charCodeAt s j)))) (recur (inc j)) j))
              tok (vs.core/byte-subs s i j)
              c0 (.charCodeAt tok 0)]
          [(cond (= tok "nil") nil (= tok "true") true (= tok "false") false
                 (= c0 58) (keyword (subs tok 1))
                 (or (<= 48 c0 57) (and (= c0 45) (> (count tok) 1) (<= 48 (.charCodeAt tok 1) 57)))
                 (or (parse-long tok) (refuse :corrupt (str "build-cas: bad integer " tok) {}))
                 :else (symbol tok))
           j])))))

(defn read-canonical
  "the value of a canonical-EDN text; refuses :corrupt unless it is one form AND re-encodes (bk/canonical-edn) to the
   same bytes — a non-canonical text is not this store's"
  [s]
  (let [n (vs.core/byte-count s)
        [v j] (try (read-at s 0 n)
                   (catch Exception e
                     (if (:cas/error (ex-data e)) (throw e) (refuse :corrupt (str "build-cas: unreadable EDN: " (ex-message e)) {}))))]
    (when-not (= j n) (refuse :corrupt "build-cas: trailing bytes after the form" {}))
    (when-not (= s (bk/canonical-edn v)) (refuse :corrupt "build-cas: text is not canonical EDN" {}))
    v))

;; ── the file system (one wasi arm each; a failure is the errno as a number) ────────────────────────────────────

(defn read-file "the file's bytes, or nil" [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))
(defn- stat [p] (let [r (wasi/path-filestat p)] (if (number? r) nil r)))
(defn- stat-type [p] (let [r (stat p)] (when r (.charCodeAt r 16))))
(defn exists? [p] (some? (stat-type p)))
(defn dir? [p] (= 3 (stat-type p)))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn mtime-ms "p's modification time in epoch milliseconds (filestat mtim @48, ns), or nil" [p]
  (let [r (stat p)] (when r (quot (u64-at r 48) 1000000))))

(defn mkdirs! [p]
  (when-not (dir? p)
    (let [i (loop [i (dec (vs.core/byte-count p))] (cond (<= i 0) 0 (= (.charCodeAt p i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (vs.core/byte-subs p 0 i)))
      (wasi/path-create-directory p))))

(defn list-dir "the names in directory p (without . and ..), or nil" [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil acc)
        (let [n (vs.core/byte-count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (vs.core/byte-subs r (+ k 24) (+ k 24 nl))]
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

;; ── the build lock (an atomic mkdir of <root>/lock; aot.cljc's abandoned-lock rule) ─────────────────────────────

(def lock-tries 200)          ;; × 25 ms: a live holder gets 5 s before a waiter refuses
(def lock-stale-ms 1800000)   ;; aot.cljc's :lock-timeout-ms default: a lock older than 30 min is abandoned

(defn lock!
  "takes <root>/lock (mkdir is atomic: errno 20 while another holds it), retrying every 25 ms up to tries times. A
   lock whose mtime is more than stale-ms old is treated as abandoned (cohost aot.cljc ensure!): it is removed and
   the take retried. true, or refuses :locked"
  ([root] (lock! root lock-tries lock-stale-ms))
  ([root tries] (lock! root tries lock-stale-ms))
  ([root tries stale-ms]
   (let [p (cat* root "/lock")]
     (loop [k 0]
       (let [e (wasi/path-create-directory p)
             m (when-not (= e 0) (mtime-ms p))]
         (cond (= e 0) true
               (and (some? m) (> (- (System/currentTimeMillis) m) stale-ms))
               (do (wasi/path-remove-directory p) (recur (inc k)))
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
      (let [n (vs.core/byte-count t)
            ok (and (> n 81) (= (vs.core/byte-subs t 0 15) (cat* version-line " ")) (= (.charCodeAt t (dec n)) 10)
                    (= (.charCodeAt t 79) 32))
            d (when ok (vs.core/byte-subs t 15 79))
            sz (when ok (parse-long (vs.core/byte-subs t 80 (dec n))))]
        (if (and ok (digest? d) (some? sz)) [d sz] (refuse :corrupt (cat* "build-cas: malformed marker " p) {:path p}))))))

;; ── tiers ───────────────────────────────────────────────────────────────────────────────────────────────────────

(defn mem-tier "tier 1: an in-memory store (one process)" []
  {:tier 1 :blobs (atom {}) :acs (atom {})})

(defn default-root []
  (or (System/getenv "VS_BUILD_CAS") (cat* (or (System/getenv "HOME") "") "/.cache/vs-build")))

(defn disk-tier "tier 2: the disk store at root (created with its layout when absent); refuses a root whose VERSION
   is another store's"
  ([] (disk-tier (default-root)))
  ([root]
   (mkdirs! (cat* root "/cas")) (mkdirs! (cat* root "/ac")) (mkdirs! (cat* root "/tmp")) (mkdirs! (cat* root "/log"))
   (let [vp (cat* root "/VERSION") v (read-file vp)]
     (cond (nil? v) (publish! root vp "VERSION" (cat* version-line "\n"))
           (not (= v (cat* version-line "\n"))) (refuse :bad-root (cat* "build-cas: " root " is not a vs-build-cas 1 store") {:root root})))
   {:tier 2 :root root}))

(def trust-instances #{"team/main" "team/fetch" "team/local"})

(defn remote-stub
  "tier 3: a fake remote — the local directory dir in tier 2's layout, read only, no networking. With an instance
   name (§3.3's trust tiers: team/main, team/fetch, team/local) it reads dir/<instance>; another name is refused"
  ([dir] {:tier 3 :root dir :read-only true})
  ([dir instance]
   (when-not (contains? trust-instances instance)
     (refuse :bad-instance (str "build-cas: unknown trust-tier instance " instance) {:instance instance}))
   {:tier 3 :root (cat* dir "/" instance) :instance instance :read-only true}))

(defn blob-path [t d] (cat* (:root t) "/cas/" d))
(defn ac-path [t k] (cat* (:root t) "/ac/" k))

(defn- verified "s when its digest is d (and its size sz when given), else refuses :corrupt" [s d sz where]
  (let [got (digest s)]
    (when-not (= got d)
      (refuse :corrupt (cat* "build-cas: corrupt entry " d " in " where ": its bytes digest to " got)
              {:digest d :actual got :where where}))
    (when (and (some? sz) (not (= sz (vs.core/byte-count s))))
      (refuse :corrupt (cat* "build-cas: corrupt entry " d " in " where ": size " (str (vs.core/byte-count s)) " not " (str sz))
              {:digest d :where where}))
    s))

(defn- file-get "the verified bytes at path p under its marker p.ok; nil on a miss" [p where]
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
      (publish! root (cat* p ".ok") (cat* nm ".ok") (marker-text (digest s) (vs.core/byte-count s))))))

(defn- put-known!
  "stores bytes s, whose digest is d, in tier t (put!'s body, the digest computed once by the caller); d"
  [t s d]
  (case (:tier t)
    1 (do (swap! (:blobs t) assoc d s) d)
    2 (let [p (blob-path t d)
            ok (try (some? (file-get p "tier 2")) (catch Exception e false))]
        (when-not ok (file-put! (:root t) p d s))
        d)
    3 (refuse :read-only "build-cas: the tier-3 stub is read only" {})))

(defn put!
  "stores x's bytes in tier t under their digest; the digest. A published, verified entry is not rewritten; a
   missing or corrupt one is (re)published. Tier 3 refuses :read-only."
  [t x]
  (let [s (bytes-of x)] (put-known! t s (digest s))))

(defn get-blob
  "the bytes stored under digest d in tier t, nil on a miss; an entry whose bytes no longer digest to d is REFUSED
   (ex-info {:cas/error :corrupt})"
  [t d]
  (need-digest d "the blob digest")
  (case (:tier t)
    1 (let [s (get @(:blobs t) d)] (when-not (nil? s) (verified s d nil "tier 1")))
    (2 3) (file-get (blob-path t d) (str "tier " (:tier t)))))

(defn has? "true when tier t holds a verified blob d" [t d] (some? (get-blob t d)))

(defn blob-digests "the digests published in a disk tier (marker present), sorted" [t]
  (b/sort-strings
   (vec (keep (fn [n] (when (and (= 67 (count n)) (= (subs n 64 67) ".ok")) (subs n 0 64)))
              (or (list-dir (cat* (:root t) "/cas")) [])))))

;; ── manifests ───────────────────────────────────────────────────────────────────────────────────────────────────

(defn- clean-name [nm]
  (when (or (not (string? nm)) (= 0 (count nm)))
    (refuse :bad-name (str "build-cas: an output name is a non-empty string: " (pr-str nm)) {:name nm}))
  nm)

(defn manifest
  "the manifest map of an action's result: action the §3.3 action map; exit an integer; log [digest size] or nil;
   outputs {name [digest size]}"
  [action exit log outputs]
  (let [a (keyed-action action) k (bk/action-key a)]
    (cond-> {:key k :action a :unit (action-unit action) :exit exit
             :outputs (into {} (map (fn [[nm [d sz]]] (need-digest d (str "output " nm)) [(clean-name nm) {:digest d :size sz}]) outputs))}
      (some? log) (assoc :log (let [[d sz] log] (need-digest d "the log digest") {:digest d :size sz})))))

(defn manifest-text "the manifest's bytes: its canonical EDN (bk/canonical-edn)" [m] (bk/canonical-edn m))

(defn parse-manifest
  "the manifest of its bytes: canonical EDN, re-keying to its own :key; anything else refuses :corrupt"
  [s]
  (let [m (read-canonical s)]
    (when-not (and (map? m) (digest? (:key m)) (map? (:action m)) (map? (:outputs m)) (integer? (:exit m)))
      (refuse :corrupt "build-cas: malformed manifest" {}))
    (when-not (= (:key m) (bk/action-key (:action m)))
      (refuse :corrupt (str "build-cas: manifest's action does not re-key to " (:key m)) {:key (:key m)}))
    (unit-of (:unit m))
    m))

(defn log-line [m md]
  (cat* (bk/canonical-edn {:ms (System/currentTimeMillis) :key (:key m) :unit (:unit m) :exit (:exit m) :manifest md}) "\n"))

(defn- put-manifest-text!
  "put-manifest!'s body with the manifest's bytes s and their digest md given (serialized once by the caller)"
  [t m s md]
  (let [k (:key m)]
    (need-digest k "the action key")
    (case (:tier t)
      1 (do (swap! (:acs t) assoc k [s md]) md)
      2 (do (file-put! (:root t) (ac-path t k) k s)
            (let [e (wasi/path-write (cat* (:root t) "/log/actions.log") (log-line m md) 1)]
              (when-not (= e 0) (refuse :io (str "build-cas: cannot append the action log (errno " e ")") {:errno e})))
            md)
      3 (refuse :read-only "build-cas: the tier-3 stub is read only" {}))))

(defn put-manifest!
  "publishes manifest m under its action key in tier t, and appends its line to the action log (disk tiers); the
   digest of the manifest bytes"
  [t m]
  (let [s (manifest-text m)] (put-manifest-text! t m s (digest s))))

(defn- get-manifest-entry
  "[manifest bytes] stored under action key k in tier t; nil on a miss (get-manifest's checks)"
  [t k]
  (need-digest k "the action key")
  (let [s (case (:tier t)
            1 (when-let [[s md] (get @(:acs t) k)] (verified s md nil "tier 1 ac"))
            (2 3) (file-get (ac-path t k) (str "tier " (:tier t) " ac")))]
    (when-not (nil? s)
      (let [m (parse-manifest s)]
        (when-not (= (:key m) k) (refuse :corrupt (cat* "build-cas: manifest under " k " names key " (str (:key m))) {:key k}))
        [m s]))))

(defn get-manifest
  "the manifest stored under action key k in tier t; nil on a miss. Refused :corrupt when its bytes do not match
   their recorded digest, are not canonical, sit under another key, or do not re-key to k"
  [t k]
  (first (get-manifest-entry t k)))

(defn- split-nl [s] (loop [n (vs.core/byte-count s) st 0 i 0 out []]
                      (cond (= i n) (if (< st i) (conj out (vs.core/byte-subs s st i)) out)
                            (= (.charCodeAt s i) 10) (recur n (inc i) (inc i) (conj out (vs.core/byte-subs s st i)))
                            :else (recur n st (inc i) out))))

(defn action-log "the disk tier's action log, oldest first: one map per line" [t]
  (mapv read-canonical (split-nl (or (read-file (cat* (:root t) "/log/actions.log")) ""))))

(defn record-action-tiers!
  "stores an action's result in each tier of tiers: each output's bytes and the log's bytes as blobs, then the
   manifest, under bk/action-key of action. Every digest, the key and the manifest's bytes are computed ONCE for all
   the tiers (W2-C overhead fix: per tier they were recomputed — the key and the canonical EDN dominate a publish).
   outputs is {name bytes}; the manifest map"
  [tiers action exit log-bytes outputs]
  (let [blob (fn [x] (let [s (bytes-of x)] [s (digest s) (vs.core/byte-count s)]))
        outs (into {} (map (fn [[nm x]] [nm (blob x)]) outputs))
        lg (when (some? log-bytes) (blob log-bytes))
        m (manifest action exit (when lg [(nth lg 1) (nth lg 2)])
                    (into {} (map (fn [[nm b]] [nm [(nth b 1) (nth b 2)]]) outs)))
        s (manifest-text m)
        md (digest s)]
    (doseq [t tiers]
      (doseq [[_ b] outs] (put-known! t (nth b 0) (nth b 1)))
      (when lg (put-known! t (nth lg 0) (nth lg 1)))
      (put-manifest-text! t m s md))
    m))

(defn record-action!
  "stores an action's result in tier t: each output's bytes and the log's bytes as blobs, then the manifest, under
   bk/action-key of action. outputs is {name bytes}; the manifest map"
  [t action exit log-bytes outputs]
  (record-action-tiers! [t] action exit log-bytes outputs))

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

(defn stack-get-manifest
  "[tier manifest] of action key k from the first tier whose action cache holds it, the manifest promoted into each
   writable tier before it (put-manifest!: a tier-2 promotion appends its action-log line); a corrupt manifest in a
   tier is refused (noted in :refused as [tier k]) and the lookup goes on; nil on a miss. The manifest's blobs are
   not copied — stack-get promotes each when it is read"
  [st k]
  (loop [ts (:tiers st) seen []]
    (if (empty? ts)
      nil
      (let [t (first ts)
            e (try (get-manifest-entry t k)
                   (catch Exception e
                     (if (= :corrupt (:cas/error (ex-data e)))
                       (do (swap! (:refused st) conj [(:tier t) k]) nil)
                       (throw e))))]
        (if (nil? e)
          (recur (rest ts) (conj seen t))
          ;; promoted with the bytes read (W2-C overhead fix: no re-serialization of the manifest)
          (let [[m s] e md (digest s)]
            (doseq [w seen] (when-not (:read-only w) (put-manifest-text! w m s md)))
            [(:tier t) m]))))))
