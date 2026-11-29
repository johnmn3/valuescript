(ns build-cas-test
  "W2-A gate suite for vs.toolchain.build-cas (IMPL-PLAN §3.3): digests and units, the tier-1 and tier-2 put→get
   round trip byte for byte (all 256 byte values, the empty blob, a 200,000-byte blob), the tier-2 layout and its
   markers, the publish discipline (an entry without its marker is a miss; the build lock), CORRUPT-ENTRY REFUSAL
   (the fixture: a published blob whose file is overwritten with other bytes of the same length, one cut short, a
   doctored manifest, a manifest that no longer re-keys, one under another key, non-canonical text, doctored tier-1
   values), keys and digests from vs.toolchain.build-keys, result manifests (canonical EDN, round trip), the action
   log, the abandoned-lock rule, and
   the tier-3 read-only stub with the tier stack's promotion and repair. Files live under /.vs-src-test/build-cas
   (gitignored), removed before each test."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-keys :as bk]
            [vs.toolchain.build-cas :as cas]))

(b/init-bytes!)

(def root "/.vs-src-test/build-cas")

(defn rm-rf! [p]
  (let [r (wasi/path-filestat p)]
    (cond (number? r) nil
          (= 3 (.charCodeAt r 16)) (do (doseq [n (or (cas/list-dir p) [])] (rm-rf! (str p "/" n)))
                                       (wasi/path-remove-directory p))
          :else (wasi/path-unlink-file p))))

(defn fresh! [] (rm-rf! root) (cas/mkdirs! root))

(defn err-of "the :cas/error of f's throw, or :no-throw" [f]
  (try (f) :no-throw (catch Exception e (or (:cas/error (ex-data e)) [:other (ex-message e)]))))

(def all-bytes (b/bytes-of-ints (range 256)))
(def big (b/join-bytes (repeat 781 all-bytes)))   ;; 199,936 bytes
(def big (b/join-bytes [big (subs all-bytes 0 64)]))   ;; 200,000 bytes

(defn mismatches "the count of byte positions where a and b differ (and the length difference)" [a b]
  (let [na (count a) nb (count b) m (min na nb)]
    (+ (Math/abs (- na nb))
       (loop [i 0 n 0] (if (>= i m) n
                         (recur (inc i) (if (= (.charCodeAt a i) (.charCodeAt b i)) n (inc n))))))))

(deftest digests-and-units
  (testing "the digest is sha256, lowercase hex (FIPS 180-4 'abc' vector)"
    (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" (cas/digest "abc")))
    (is (= "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" (cas/digest ""))))
  (testing "digest? accepts 64 lowercase hex only"
    (is (cas/digest? (cas/digest "abc")))
    (is (not (cas/digest? "ABC")))
    (is (not (cas/digest? (str "BA7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"))))
    (is (not (cas/digest? nil))))
  (testing "units: :ns default; :record and :lib named; others refused"
    (is (= :ns (cas/unit-of nil)))
    (is (= [:ns :record :lib] (mapv cas/unit-of [:ns :record :lib])))
    (is (= :bad-unit (err-of #(cas/unit-of :file)))))
  (testing "a get by a non-digest is refused"
    (is (= :bad-digest (err-of #(cas/get-blob (cas/mem-tier) "nope"))))))

(deftest tier1-round-trip
  (let [t (cas/mem-tier)]
    (doseq [[nm s] [["all-256" all-bytes] ["empty" ""] ["big" big] ["text" "hello, cas\n"]]]
      (testing (str "put→get byte-identical: " nm)
        (let [d (cas/put! t s) g (cas/get-blob t d)]
          (is (= d (cas/digest s)))
          (is (= (count s) (count g)))
          (is (= 0 (mismatches s g)))
          (is (= s g)))))
    (testing "a miss is nil"
      (is (nil? (cas/get-blob t (cas/digest "never stored")))))
    (testing "corrupt tier-1 value refused"
      (let [d (cas/put! t "precious")]
        (swap! (:blobs t) assoc d "tampered")
        (is (= :corrupt (err-of #(cas/get-blob t d))))))))

(deftest tier2-round-trip-and-layout
  (fresh!)
  (let [t (cas/disk-tier root)]
    (testing "the store's version line"
      (is (= "vs-build-cas 1\n" (cas/read-file (str root "/VERSION")))))
    (doseq [[nm s] [["all-256" all-bytes] ["empty" ""] ["big" big]]]
      (testing (str "put→get byte-identical through disk: " nm)
        (let [d (cas/put! t s) g (cas/get-blob t d) f (cas/read-file (cas/blob-path t d))]
          (is (= (str root "/cas/" d) (cas/blob-path t d)))
          (is (= 0 (mismatches s g)))
          (is (= s g))
          (is (= s f))
          (is (= (str "vs-build-cas 1 " d " " (count s) "\n") (cas/read-file (str (cas/blob-path t d) ".ok")))))))
    (testing "200,000-byte blob size on disk"
      (is (= 200000 (count big)))
      (is (= 200000 (count (cas/get-blob t (cas/digest big))))))
    (testing "a second put of the same bytes publishes nothing new; 3 blobs listed"
      (cas/put! t all-bytes)
      (is (= 3 (count (cas/blob-digests t))))
      (is (= (vec (sort [(cas/digest all-bytes) (cas/digest "") (cas/digest big)])) (cas/blob-digests t))))
    (testing "the staging dir is empty after publishing and the lock is released"
      (is (= [] (cas/list-dir (str root "/tmp"))))
      (is (not (cas/exists? (str root "/lock")))))
    (testing "a second process sees the store: a fresh tier over the same root"
      (is (= all-bytes (cas/get-blob (cas/disk-tier root) (cas/digest all-bytes)))))
    (testing "a root holding another store is refused"
      (cas/mkdirs! (str root "-other"))
      (wasi/path-write (str root "-other/VERSION") "something else\n" 0)
      (is (= :bad-root (err-of #(cas/disk-tier (str root "-other")))))
      (rm-rf! (str root "-other")))))

(deftest corrupt-entry-refused
  (fresh!)
  (let [t (cas/disk-tier root)
        good "the bytes the digest names"
        d (cas/put! t good)
        p (cas/blob-path t d)]
    (testing "FIXTURE: the stored file overwritten with other bytes of the same length"
      (is (= 0 (wasi/path-write p "THE BYTES THE DIGEST NAMES" 0)))
      (is (= (count good) (count (cas/read-file p))))
      (is (= :corrupt (err-of #(cas/get-blob t d))))
      (is (= (cas/digest "THE BYTES THE DIGEST NAMES")
             (try (cas/get-blob t d) nil (catch Exception e (:actual (ex-data e)))))))
    (testing "FIXTURE: the stored file cut short"
      (is (= 0 (wasi/path-write p (subs good 0 10) 0)))
      (is (= :corrupt (err-of #(cas/get-blob t d)))))
    (testing "FIXTURE: the stored file removed under its marker"
      (is (= 0 (wasi/path-unlink-file p)))
      (is (= :corrupt (err-of #(cas/get-blob t d)))))
    (testing "a put of the true bytes repairs the entry"
      (is (= d (cas/put! t good)))
      (is (= good (cas/get-blob t d))))
    (testing "an entry without its marker (an interrupted publish) is a miss, not a hit"
      (let [s "half published" d2 (cas/digest s) p2 (cas/blob-path t d2)]
        (cas/mkdirs! (subs p2 0 (- (count p2) 65)))
        (wasi/path-write p2 s 0)
        (is (nil? (cas/get-blob t d2)))))
    (testing "a malformed marker is refused"
      (wasi/path-write (str p ".ok") "garbage\n" 0)
      (is (= :corrupt (err-of #(cas/get-blob t d)))))))

(def action1
  {:rule :vs/compile-1 :tool {:id :vs-aot :digest (cas/digest "tool")} :cmd ["vs" "compile" "mini/core.vs"]
   :env [["VS_ENGINE" "wasmtime"]] :inputs [(cas/digest "u2") (cas/digest "u1")] :sister :vs
   :unit {:unit :ns :sister :vs :name 'mini.core} :grant #{:wasi:filesystem/read :wasi:filesystem/write}})
(def action2 (assoc action1 :unit {:unit :record :sister :vs :name 'vs.kernel/boot} :cmd ["vs" "compile" "boot"]))
(def k1 (bk/action-key action1))
(def k2 (bk/action-key action2))

(defn republish! "rewrites an entry AND its marker consistently (a well-formed but doctored entry)" [p s]
  (wasi/path-write p s 0)
  (wasi/path-write (str p ".ok") (cas/marker-text (cas/digest s) (count s)) 0))

(deftest keys-are-build-keys
  (testing "blob digests are bk/bytes-digest; action keys are bk/action-key"
    (is (= (bk/bytes-digest all-bytes) (cas/digest all-bytes)))
    (is (cas/digest? k1))
    (is (not= k1 k2)))
  (testing "the stored action is the keyed action: collection order never moves the key"
    (is (= k1 (bk/action-key (cas/keyed-action action1))))
    (is (= k1 (:key (cas/manifest (assoc action1 :inputs (reverse (:inputs action1)) :env {"VS_ENGINE" "wasmtime"}) 0 nil {})))))
  (testing "the unit kind comes from the action's W1-B unit map; :ns default"
    (is (= :ns (cas/action-unit action1)))
    (is (= :record (cas/action-unit action2)))
    (is (= :lib (cas/action-unit (assoc action1 :unit :lib))))
    (is (= :ns (cas/action-unit (dissoc action1 :unit))))
    (is (= :bad-unit (err-of #(cas/action-unit (assoc action1 :unit {:unit :file})))))))

(deftest canonical-reader
  (testing "read-canonical inverts bk/canonical-edn"
    (doseq [v [nil true false 0 -7 42 "plain" "a\"b\\c\nd\re\tf" (str (char 1) (char 31)) :k :ns/k 'sym 'a.b/c
               [] {} #{} [1 :a "x"] {:b 1 :a {:z [#{:q :p}]}} #{"x" "y"}]]
      (is (= v (cas/read-canonical (bk/canonical-edn v))))))
  (testing "a manifest round-trips through its canonical bytes"
    (let [m (cas/manifest action1 0 [(cas/digest "log") 3] {"a.rec" [(cas/digest "r") 1]})]
      (is (= m (cas/read-canonical (cas/manifest-text m))))))
  (testing "non-canonical or malformed text is refused"
    (is (= :corrupt (err-of #(cas/read-canonical "{:b 1 :a 2}"))))
    (is (= :corrupt (err-of #(cas/read-canonical "[1  2]"))))
    (is (= :corrupt (err-of #(cas/read-canonical "[1 2"))))
    (is (= :corrupt (err-of #(cas/read-canonical "[1] [2]"))))))

(deftest manifests-and-action-log
  (fresh!)
  (let [t (cas/disk-tier root)
        m (cas/record-action! t action1 0 "compiled ok\n" {"b.wasm" all-bytes "a.rec" "record"})]
    (testing "the manifest names its key, the keyed action, the unit (:ns), the exit, the log and every output"
      (is (= k1 (:key m)))
      (is (= :ns (:unit m)))
      (is (= {:digest (cas/digest "compiled ok\n") :size 12} (:log m)))
      (is (= {"a.rec" {:digest (cas/digest "record") :size 6} "b.wasm" {:digest (cas/digest all-bytes) :size 256}}
             (:outputs m))))
    (testing "manifest round trip through disk"
      (is (= m (cas/get-manifest t k1))))
    (testing "the manifest bytes are bk/canonical-edn of the manifest, under ac/<action-key>"
      (is (= (str root "/ac/" k1) (cas/ac-path t k1)))
      (is (= (bk/canonical-edn m) (cas/read-file (cas/ac-path t k1)))))
    (testing "outputs and log are fetchable by the manifest's digests"
      (is (= all-bytes (cas/get-blob t (:digest (get (:outputs m) "b.wasm")))))
      (is (= "compiled ok\n" (cas/get-blob t (:digest (:log m))))))
    (testing ":record carried from the action; exit kept; a bad output name refused"
      (cas/record-action! t action2 1 nil {"x" "y"})
      (is (= :record (:unit (cas/get-manifest t k2))))
      (is (= 1 (:exit (cas/get-manifest t k2))))
      (is (= :bad-name (err-of #(cas/record-action! t action2 0 nil {"" "y"})))))
    (testing "the action log holds one canonical line per published manifest"
      (let [ls (cas/action-log t)]
        (is (= 2 (count ls)))
        (is (= [k1 :ns 0] [(:key (first ls)) (:unit (first ls)) (:exit (first ls))]))
        (is (= (cas/digest (bk/canonical-edn m)) (:manifest (first ls))))
        (is (= [k2 :record 1] [(:key (second ls)) (:unit (second ls)) (:exit (second ls))]))))
    (testing "a miss is nil"
      (is (nil? (cas/get-manifest t (cas/digest "no such action")))))
    (testing "FIXTURE: a doctored manifest (exit 0 → 9, marker untouched) is refused"
      (let [p (cas/ac-path t k1) s (cas/read-file p) i (clojure.string/index-of s ":exit 0")]
        (wasi/path-write p (str (subs s 0 i) ":exit 9" (subs s (+ i 7))) 0)
        (is (= :corrupt (err-of #(cas/get-manifest t k1))))))
    (testing "FIXTURE: a well-formed manifest whose action no longer re-keys to its key is refused"
      (republish! (cas/ac-path t k1) (bk/canonical-edn (assoc-in m [:action :cmd] ["vs" "compile" "other.vs"])))
      (is (= :corrupt (err-of #(cas/get-manifest t k1)))))
    (testing "FIXTURE: a manifest filed under another action's key is refused"
      (republish! (cas/ac-path t k1) (cas/read-file (cas/ac-path t k2)))
      (is (= :corrupt (err-of #(cas/get-manifest t k1)))))
    (testing "FIXTURE: non-canonical manifest text (with a matching marker) is refused"
      (republish! (cas/ac-path t k1) (str " " (bk/canonical-edn m)))
      (is (= :corrupt (err-of #(cas/get-manifest t k1)))))
    (testing "republishing the true result repairs it"
      (cas/record-action! t action1 0 "compiled ok\n" {"b.wasm" all-bytes "a.rec" "record"})
      (is (= m (cas/get-manifest t k1))))))

(deftest tier1-manifests
  (let [t (cas/mem-tier) m (cas/record-action! t action1 0 nil {"o" "out"})]
    (is (= m (cas/get-manifest t k1)))
    (testing "FIXTURE: a doctored tier-1 manifest is refused"
      (swap! (:acs t) update k1 (fn [[s md]] [(str s " ") md]))
      (is (= :corrupt (err-of #(cas/get-manifest t k1)))))))

(deftest tier3-stub-and-stack
  (fresh!)
  (let [remote-root (str root "/remote")
        rw (cas/disk-tier remote-root)   ;; populates the fake remote's directory
        _ (cas/put! rw "from the remote")
        r (cas/remote-stub remote-root)
        t1 (cas/mem-tier)
        t2 (cas/disk-tier (str root "/local"))
        st (cas/stack [t1 t2 r])
        d (cas/digest "from the remote")]
    (testing "the stub reads the directory and refuses writes"
      (is (= "from the remote" (cas/get-blob r d)))
      (is (= :read-only (err-of #(cas/put! r "x"))))
      (is (= :read-only (err-of #(cas/put-manifest! r (cas/manifest action1 0 nil {}))))))
    (testing "§3.3 trust-tier instances: team/main, team/fetch, team/local read as subdirectories; others refused"
      (let [rw2 (cas/disk-tier (str remote-root "/team/fetch"))]
        (cas/put! rw2 "fetched")
        (is (= "fetched" (cas/get-blob (cas/remote-stub remote-root "team/fetch") (cas/digest "fetched"))))
        (is (nil? (cas/get-blob (cas/remote-stub remote-root "team/main") (cas/digest "fetched"))))
        (is (= :bad-instance (err-of #(cas/remote-stub remote-root "team/other"))))))
    (testing "a stack miss in tiers 1-2 is served by tier 3 and promoted into both"
      (is (nil? (cas/get-blob t1 d)))
      (is (nil? (cas/get-blob t2 d)))
      (is (= "from the remote" (cas/stack-get st d)))
      (is (= "from the remote" (cas/get-blob t1 d)))
      (is (= "from the remote" (cas/get-blob t2 d))))
    (testing "a corrupt tier-2 entry is refused, noted, served from tier 3 and repaired"
      (let [t1b (cas/mem-tier) st2 (cas/stack [t1b t2 r])]
        (wasi/path-write (cas/blob-path t2 d) "FROM THE REMOTE" 0)
        (is (= "from the remote" (cas/stack-get st2 d)))
        (is (= [[2 d]] @(:refused st2)))
        (is (= "from the remote" (cas/get-blob t2 d)))))
    (testing "a miss everywhere is nil"
      (is (nil? (cas/stack-get st (cas/digest "nowhere")))))))

(deftest build-lock
  (fresh!)
  (let [t (cas/disk-tier root)]
    (testing "the lock is an atomic mkdir: a second taker is refused while it is held, then succeeds"
      (is (true? (cas/lock! root 0)))
      (is (cas/dir? (str root "/lock")))
      (is (= :locked (err-of #(cas/lock! root 2))))
      (is (= :locked (err-of #(cas/put! t "while locked" ))))
      (cas/unlock! root)
      (is (not (cas/exists? (str root "/lock"))))
      (is (= "after" (cas/get-blob t (cas/put! t "after")))))
    (testing "aot.cljc's abandoned-lock rule: a lock older than the stale bound is broken; a fresh one is not"
      (cas/mkdirs! (str root "/lock"))
      (is (= :locked (err-of #(cas/lock! root 2 1800000))))
      (Thread/sleep 30)
      (is (true? (cas/lock! root 0 10)))
      (cas/unlock! root))))

(deftest manifest-stack
  (fresh!)
  (let [remote-root (str root "/mremote")
        rw (cas/disk-tier remote-root)
        m (cas/record-action! rw action1 0 nil {"o" "out"})
        k (:key m)
        r (cas/remote-stub remote-root)
        t1 (cas/mem-tier)
        t2 (cas/disk-tier (str root "/mlocal"))
        st (cas/stack [t1 t2 r])]
    (testing "a manifest only in tier 3 is served from tier 3 and promoted into tiers 1 and 2"
      (is (nil? (cas/get-manifest t1 k)))
      (is (= [3 m] (cas/stack-get-manifest st k)))
      (is (= m (cas/get-manifest t1 k)))
      (is (= m (cas/get-manifest t2 k))))
    (testing "the next lookup is a tier-1 hit"
      (is (= [1 m] (cas/stack-get-manifest st k))))
    (testing "a corrupt tier-2 manifest is refused, noted, and the lookup goes on to tier 3"
      (let [st2 (cas/stack [(cas/mem-tier) t2 r])]
        (wasi/path-write (cas/ac-path t2 k) "{:key \"x\"}" 0)
        (is (= [3 m] (cas/stack-get-manifest st2 k)))
        (is (= [[2 k]] @(:refused st2)))))
    (testing "a miss everywhere is nil"
      (is (nil? (cas/stack-get-manifest st (cas/digest "no such key")))))))

(deftest record-action-tiers-once
  (let [r (str root "-tiers")
        t1 (cas/mem-tier) t2 (cas/disk-tier r)
        a {:rule :r/x-1 :tool {:id "t" :digest "d"} :cmd ["c"] :env {} :inputs [] :sister :vs :unit :ns :grant nil}
        m (cas/record-action-tiers! [t1 t2] a 0 "log bytes" {"out" "out bytes"})
        k (:key m)]
    (testing "one manifest, published to both tiers, byte-identical to record-action! into each"
      (is (= m (cas/get-manifest t1 k)))
      (is (= m (cas/get-manifest t2 k)))
      (is (= (cas/manifest-text m) (cas/manifest-text (cas/record-action! (cas/mem-tier) a 0 "log bytes" {"out" "out bytes"}))))
      (is (= "out bytes" (cas/get-blob t2 (:digest (get (:outputs m) "out")))))
      (is (= "log bytes" (cas/get-blob t1 (:digest (:log m))))))
    (testing "a tier-2 hit promotes the bytes it read into tier 1"
      (let [f1 (cas/mem-tier)
            st (cas/stack [f1 t2])
            [tier hm] (cas/stack-get-manifest st k)]
        (is (= 2 tier))
        (is (= m hm))
        (is (= [1 m] (cas/stack-get-manifest st k)))
        (is (= (cas/manifest-text m) (first (get @(:acs f1) k))))))))
