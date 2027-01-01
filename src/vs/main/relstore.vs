(ns vs.main.relstore
  "vs.main.relstore — the git-branch backend of the release's blob store (docs/release-model-PLAN.md §9 D5; John 2026-12-06
   2:11 PM ET: \"Put the blob store behind a small fetch/put interface so a workerd network-atom store can replace the
   branch later\"). toolchain/release.vs speaks only the FILE store (<store>/sha256/<hex>: fetch / put / has?, every fetch
   sha-verified there); this mirrors such a store to and from the artifacts branch r8-artifacts/records-image, one blob a
   file at sha256/<hex>, over the host's git. A network-atom store replaces this file, not release.vs. The bash
   toolchain/release-store it replaced: the same branch, cache, lines and exit codes.

     pull   fetch the branch (shallow, into <store>/.git-cache) and copy into <store> every blob <tree>/release/RELEASE.edn
            and toolchain/release.pin name that <store> lacks
     push   commit every blob they name that the branch lacks, and push the branch (fast-forward only, never forced)"
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.base.crypto :as crypto]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def branch "r8-artifacts/records-image")

(defn- hex64-at "the 64 lowercase hex digits of t at i that a `\"` ends, or nil" [t i]
  (let [e (+ i 64)]
    (when (and (< e (count t)) (= (.charCodeAt t e) 34)
               (every? (fn [k] (let [c (.charCodeAt t k)] (or (<= 48 c 57) (<= 97 c 102)))) (range i e)))
      (subs t i e))))

(defn- shas-after "the shas that follow each occurrence of `lead` in t" [t lead]
  (loop [p 0 out []]
    (let [i (str/index-of t lead p)]
      (if (nil? i) out (let [s (+ i (count lead)) x (hex64-at t s)] (recur s (if x (conj out x) out)))))))

(defn blobs
  "the blobs a release names, sorted, each once: the jars of RELEASE.edn's text `man`, and the precompiled release tool
   release.pin's text `pin` (nil: no pin) names. Not the :pair's sha (vs release pair): the pair is the tree's own
   src/vs/kernel/wasm/valuescript.wasm, in git, never a blob"
  [man pin]
  (let [pair (set (shas-after man ":pair {:sha256 \""))
        tool (keep (fn [l] (let [ws (remove (fn [w] (= w "")) (str/split l #"[ \t]+"))] (when (and (= (first ws) "wasm") (second ws)) (second ws))))
                   (str/split-lines (or pin "")))]
    (vec (sort (distinct (concat (remove pair (shas-after man ":sha256 \"")) tool))))))

(def ^:private b64 "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")

(defn base64 "the base64 text (RFC 4648 §4, padded) of a byte string" [s]
  (let [n (count s) at (fn [i] (if (< i n) (.charCodeAt s i) 0)) d (fn [v] (subs b64 v (inc v)))]
    (apply str (mapcat (fn [i] (let [v (+ (* 65536 (at i)) (* 256 (at (+ i 1))) (at (+ i 2)))]
                                 [(d (quot v 262144)) (d (rem (quot v 4096) 64))
                                  (if (< (+ i 1) n) (d (rem (quot v 64) 64)) "=") (if (< (+ i 2) n) (d (rem v 64)) "=")]))
                       (range 0 n 3)))))

(defn auth-env
  "the environment that gives git a CI runner's token for `remote`, {} without one or for a remote that is not GitHub over
   https. actions/checkout keeps its auth header in the checkout's own config, which a --git-dir fetch of a private remote
   never reads (\"has no r8-artifacts/records-image\": engine-prebuilt run 47827211020, linux-x86_64, on a private mirror).
   By GIT_CONFIG_*, not `git -c`: an argument is in every process listing of the machine"
  [remote token]
  (if (and token (not= token "") (str/starts-with? remote "https://github.com/"))
    {"GIT_CONFIG_COUNT" "1" "GIT_CONFIG_KEY_0" "http.https://github.com/.extraheader"
     "GIT_CONFIG_VALUE_0" (str "AUTHORIZATION: basic " (base64 (str "x-access-token:" token)))}
    {}))

(defn run
  "pull or push (`verb`) of the store directory `store` for `tree`; `remote` nil: the tree's origin -> [exit-code out err].
   Refused with 1: a tree without RELEASE.edn or without release.pin, a remote without the branch, a blob neither side
   holds. A git that fails gives its own exit code"
  [verb tree store remote token]
  (let [git (fn [args opts] (h/proc-run (into ["git"] args) (merge {:in :null :out :capture :err :capture} opts)))
        fail (fn [s] (throw (ex-info s {:relstore 1})))
        must (fn [r] (if (= 0 (:exit r)) (str/trim (str (:out r)))
                         (throw (ex-info (str "release-store: git: " (str/trim (str (:err r)))) {:relstore (:exit r)}))))
        man (str tree "/release/RELEASE.edn") pinf (str tree "/toolchain/release.pin")
        blob (fn [x] (str store "/sha256/" x))
        notes (atom "") note! (fn [s] (swap! notes str s "\n"))]
    (try
      (let [remote (or remote (must (git ["-C" tree "remote" "get-url" "origin"] {})))
            _ (when (not (fs/file? man)) (fail (str "release-store: no " man)))
            _ (when (not (fs/file? pinf)) (fail (str "release-store: no " pinf)))
            shas (blobs (fs/read-text man) (fs/read-text pinf))
            ;; one cache per remote: a branch ref fetched from one remote must never answer for another (a push to a second
            ;; remote read the first's ref as "the branch already holds it" and published a tree without the jars)
            cache (str store "/.git-cache/" (fs/hex (crypto/sha256 remote) 0 8))
            _ (fs/mkdirs (str store "/sha256"))
            _ (when (not (fs/file? (str cache "/HEAD")))
                (fs/mkdirs (str store "/.git-cache")) (must (git ["init" "-q" "--bare" cache] {})))
            gd (str "--git-dir=" cache) auth (auth-env remote token)
            ref (str "+refs/heads/" branch ":refs/heads/" branch)
            branch? (= 0 (:exit (git [gd "fetch" "-q" "--depth=1" remote ref] {:env auth})))]
        (if (= verb "pull")
          (do
            (when (not branch?) (fail (str "release-store: " remote " has no " branch)))
            ;; a blob the branch lacks does not stop the others (the engine pack pulls the release tool from a store that may
            ;; not hold the jars); the pull still fails at the end, naming it
            (let [[n miss]
                  (reduce (fn [[n miss] x]
                            (let [tmp (str (blob x) ".tmp")]
                              (cond (fs/file? (blob x)) [n miss]
                                    (= 0 (:exit (git [gd "show" (str branch ":sha256/" x)] {:out :file :out-file tmp})))
                                    (do (fs/rename tmp (blob x)) [(inc n) miss])
                                    :else (do (fs/unlink tmp)
                                              (note! (str "release-store: " branch " on " remote " has no blob " (subs x 0 (min 16 (count x)))))
                                              [n (inc miss)]))))
                          [0 0] shas)]
              [(if (= miss 0) 0 1) (str "release-store pull: " n " blobs copied from " branch " into " store "\n") @notes]))
          (let [w (fs/temp-dir (str store "/.git-cache") "push")
                _ (when (nil? w) (fail (str "release-store: no work directory under " store)))
                env {"GIT_DIR" cache "GIT_WORK_TREE" w "GIT_INDEX_FILE" (str w "/.index")}
                g (fn [& args] (git args {:env env}))]
            (try
              (do
                (when branch? (must (g "read-tree" branch)))
                (let [n (reduce (fn [n x]
                                  (cond (= 0 (:exit (g "cat-file" "-e" (str branch ":sha256/" x)))) n
                                        (not (fs/file? (blob x))) (fail (str "release-store: blob " x " is not in " store))
                                        :else (let [o (must (g "hash-object" "-w" (blob x)))]
                                                (must (g "update-index" "--add" "--cacheinfo" (str "100644," o ",sha256/" x))) (inc n))))
                                0 shas)]
                  (if (= n 0)
                    [0 "release-store push: the branch already holds every blob\n" ""]
                    (let [t (must (g "write-tree")) msg (str "release blobs: " n " added")
                          c (must (apply g "commit-tree" t (if branch? ["-p" branch "-m" msg] ["-m" msg])))]
                      (must (git ["push" "-q" remote (str c ":refs/heads/" branch)] {:env (merge env auth)}))
                      [0 (str "release-store push: " n " blobs -> " branch " @ " (subs c 0 12) "\n") ""]))))
              (finally (fs/rm-rf w))))))
      (catch Exception e
        (if-let [rc (:relstore (ex-data e))] [rc "" (str @notes (ex-message e) "\n")] (throw e))))))
