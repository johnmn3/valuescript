(ns build-cas-test
  "W2-A gate suite for vs.toolchain.build-cas (IMPL-PLAN §3.3): digests and units, the tier-1 and tier-2 put→get
   round trip byte for byte (all 256 byte values, the empty blob, a 200,000-byte blob), the tier-2 layout and its
   markers, the publish discipline (an entry without its marker is a miss; the build lock), CORRUPT-ENTRY REFUSAL
   (the fixture: a published blob whose file is overwritten with other bytes of the same length, one cut short, a
   doctored manifest, a doctored tier-1 value), result manifests (byte-stable text, round trip), the action log, and
   the tier-3 read-only stub with the tier stack's promotion and repair. Files live under /.vs-src-test/build-cas
   (gitignored), removed before each test."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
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
          (is (= (str root "/cas/" (subs d 0 2) "/" d) (cas/blob-path t d)))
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

(def k1 (cas/digest "action one"))
(def k2 (cas/digest "action two"))

(deftest manifests-and-action-log
  (fresh!)
  (let [t (cas/disk-tier root)
        m (cas/record-action! t k1 nil 0 "compiled ok\n" {"b.wasm" all-bytes "a.rec" "record"})]
    (testing "the manifest names the unit (:ns default), the exit, the log and every output"
      (is (= :ns (:unit m)))
      (is (= [(cas/digest "compiled ok\n") 12] (:log m)))
      (is (= {"a.rec" [(cas/digest "record") 6] "b.wasm" [(cas/digest all-bytes) 256]} (:outputs m))))
    (testing "manifest round trip through disk"
      (is (= m (cas/get-manifest t k1))))
    (testing "manifest text is byte-stable: outputs sorted, insertion order irrelevant"
      (is (= (cas/manifest-text m)
             (cas/manifest-text (assoc m :outputs (into {} (reverse (vec (:outputs m))))))))
      (is (= (str "vs-build-cas-manifest 1\nkey " k1 "\nunit ns\nexit 0\nlog " (cas/digest "compiled ok\n") " 12\n"
                  "out a.rec " (cas/digest "record") " 6\nout b.wasm " (cas/digest all-bytes) " 256\n")
             (cas/read-file (cas/ac-path t k1)))))
    (testing "outputs and log are fetchable by the manifest's digests"
      (is (= all-bytes (cas/get-blob t (first (get (:outputs m) "b.wasm")))))
      (is (= "compiled ok\n" (cas/get-blob t (first (:log m))))))
    (testing ":record and :lib units carried; a bad output name refused"
      (cas/record-action! t k2 :record 1 nil {"x" "y"})
      (is (= :record (:unit (cas/get-manifest t k2))))
      (is (= 1 (:exit (cas/get-manifest t k2))))
      (is (= :bad-name (err-of #(cas/record-action! t k2 :lib 0 nil {"has space" "y"})))))
    (testing "the action log holds one line per published manifest"
      (let [ls (cas/action-log t)]
        (is (= 2 (count ls)))
        (is (= [k1 "ns" "0"] (subvec (vec (clojure.string/split (first ls) #" ")) 1 4)))))
    (testing "a miss is nil"
      (is (nil? (cas/get-manifest t (cas/digest "no such action")))))
    (testing "FIXTURE: a doctored manifest (exit 0 → 9) is refused"
      (let [p (cas/ac-path t k1) s (cas/read-file p) i (clojure.string/index-of s "exit 0")]
        (wasi/path-write p (str (subs s 0 i) "exit 9" (subs s (+ i 6))) 0)
        (is (= :corrupt (err-of #(cas/get-manifest t k1))))))))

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
      (is (= :read-only (err-of #(cas/put-manifest! r {:key k1 :outputs {}})))))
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
      (is (= "after" (cas/get-blob t (cas/put! t "after")))))))
