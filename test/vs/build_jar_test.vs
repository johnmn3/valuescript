;; vs-test-timeout: 180
(ns build-jar-test
  "W7 PREP (item 12; IMPL-PLAN §3.7): the vs_wasm_jar packs META-INF/vs/caps.edn
   from the lockfile's proven :caps (W4-D shape). The miniature fixture's jar
   caps equal bazel.lock.edn :caps for each target; two packs are
   byte-identical; a missing or unproven lockfile entry is a hard error."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.sha256 :as sha]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))

(defn- slurp-try [a b]
  (try (slurp a) (catch Exception e (slurp b))))

(defn- label-ns [label]
  (loop [i (dec (count label))]
    (cond (< i 0) label
          (= (.charCodeAt label i) 58) (subs label (inc i))
          :else (recur (dec i)))))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def mini-lock
  (model/read-lock
   (slurp-try "test/fixtures/build/mini/bazel.lock.edn"
              "/test/fixtures/build/mini/bazel.lock.edn")))

(def mini-core-legs {:vs "mini.core.vs-leg"})
(def mini-app-legs {:vs "mini.app.vs-leg"})
(def mini-unused-legs {:vs "mini.unused.vs-leg"})
(def mini-paths-legs {:lpy "mini_paths.lpy-leg"})

(deftest crc32-iso
  (testing "CRC-32 of ASCII 123456789 is the ISO 3309 golden 0xCBF43926"
    (is (= 3421780262 (jar/crc32 "123456789")))))

(deftest mini-caps-equal-lockfile
  (testing "mini.core caps.edn :caps equals the lockfile's proven :caps for that label"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)
          caps (jar/jar-caps j)
          proven (get-in mini-lock [:caps "//src/mini:mini.core"])]
      (is (= proven (:caps caps)))
      (is (= "//src/mini:mini.core" (:label caps)))
      (is (= 1 (:vs/manifest caps)))
      (is (= proven (jar/proven-caps mini-lock "//src/mini:mini.core" [:vs])))
      (is (= (:vs proven) (get-in caps [:namespaces "mini.core" :vs :proven])))
      (is (nil? (get proven :clj)))
      (is (nil? (get proven :lpy)))
      (is (= (reduce (fn [a s] (into a s)) #{} (vals proven)) (:aggregate-world caps)))))
  (testing "live W4-B lpy leg //:mini_paths matches the lockfile entry"
    (let [j (jar/pack-jar mini-lock "//:mini_paths" "mini_paths" mini-paths-legs)
          caps (jar/jar-caps j)]
      (is (= (get-in mini-lock [:caps "//:mini_paths"]) (:caps caps)))))
  (testing "mini.app (a program, :vs only) matches the lockfile entry"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" mini-app-legs)
          caps (jar/jar-caps j)]
      (is (= (get-in mini-lock [:caps "//src/mini:mini.app"]) (:caps caps)))))
  (testing "mini.unused matches the lockfile entry"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.unused" "mini.unused" mini-unused-legs)
          caps (jar/jar-caps j)]
      (is (= (get-in mini-lock [:caps "//src/mini:mini.unused"]) (:caps caps)))))
  (testing "every miniature :caps label packs with caps.edn equal to the lock entry"
    (doseq [label (sort (keys (:caps mini-lock)))]
      (let [row (get-in mini-lock [:caps label])
            legs (into {} (map (fn [leg] [leg (str label "/" (name leg))]) (keys row)))
            caps (jar/jar-caps (jar/pack-jar mini-lock label (label-ns label) legs))]
        (is (= row (:caps caps)))))))


(deftest caps-edn-byte-equal-lockfile-proven
  "META-INF/vs/caps.edn :caps equals the miniature lockfile's proven :caps
   for every label — edn-equal and byte-equal under build-model/render-edn."
  (doseq [label (sort (keys (:caps mini-lock)))]
    (let [proven (get-in mini-lock [:caps label])
          legs (into {} (map (fn [leg] [leg (str label "/" (name leg))]) (keys proven)))
          j (jar/pack-jar mini-lock label (label-ns label) legs)
          raw (get (jar/jar-entries j) "META-INF/vs/caps.edn")
          caps (read-string raw)
          proven-bytes (model/render-edn proven)
          caps-bytes (model/render-edn (:caps caps))]
      (is (not (nil? raw)))
      (is (= proven (:caps caps)))
      (is (= proven-bytes caps-bytes))
      (is (= proven-bytes (model/render-edn (:caps (jar/jar-caps j))))))))

(deftest jar-byte-deterministic
  (testing "two packs of mini.core are the same bytes and the same sha256"
    (let [a (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)
          b (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)]
      (is (= a b))
      (is (= (sha/hex a) (sha/hex b)))
      (is (= (jar/jar-digest a) (jar/jar-digest b)))
      (is (= 64 (count (jar/jar-digest a))))))
  (testing "two packs of mini.app are the same bytes"
    (let [a (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" mini-app-legs)
          b (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" mini-app-legs)]
      (is (= a b))
      (is (= (sha/hex a) (sha/hex b)))))
  (testing "the packed jar is a readable STORE zip with caps.edn and each leg"
    (let [j (jar/pack-jar mini-lock "//src/mini:mini.core" "mini.core" mini-core-legs)
          ents (jar/jar-entries j)]
      (is (= ["META-INF/vs/caps.edn" "vs/mini.core.vs.leg"]
             (vec (sort (keys ents)))))
      (is (= "mini.core.vs-leg" (get ents "vs/mini.core.vs.leg"))))))

(deftest missing-or-unproven-is-hard-error
  (testing "a missing lockfile is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar nil "//src/mini:mini.core" "mini.core" mini-core-legs)))]
      (is (= :build-jar/missing-lock (:type (ex-data e))))
      (is (has-sub (ex-message e) "missing lockfile"))))
  (testing "a lock with no :caps key is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar {:resolved {}} "//src/mini:mini.core" "mini.core" mini-core-legs)))]
      (is (= :build-jar/missing-lock (:type (ex-data e))))))
  (testing "a label absent from lock :caps is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar mini-lock "//src/mini:no-such" "no-such" {:vs "x"})))]
      (is (= :build-jar/missing-lock-entry (:type (ex-data e))))
      (is (has-sub (ex-message e) "missing lockfile entry"))
      (is (= "//src/mini:no-such" (:label (ex-data e))))))
  (testing "a requested leg with no proven set is a hard error"
    (let [e (thrown (fn [] (jar/pack-jar mini-lock "//src/mini:mini.app" "mini.app" {:vs "x" :lpy "y"})))]
      (is (= :build-jar/unproven-lock-entry (:type (ex-data e))))
      (is (has-sub (ex-message e) "unproven lockfile entry"))
      (is (= "//src/mini:mini.app" (:label (ex-data e))))
      (is (= :lpy (:leg (ex-data e))))))
  (testing "an empty proven set is proven, not an error"
    (let [lock {:caps {"//fx:empty" {:vs #{}}}}
          caps (jar/jar-caps (jar/pack-jar lock "//fx:empty" "empty" {:vs ""}))]
      (is (= {:vs #{}} (:caps caps)))
      (is (= #{} (get-in caps [:namespaces "empty" :vs :proven]))))))

(def crc-ents [{:name "b/record" :sha "s-b" :bytes "vs-record 1\nname b\n"}
               {:name "a/fn.wasm" :sha "s-a" :bytes "\u0000asm\u0001\u0000\u0000\u0000ÿ\u0080"}
               {:name "c/empty" :sha "s-c" :bytes ""}
               {:name "d/nosha" :bytes "123456789"}])

(deftest crc-cache-identical
  (testing "image-runner-REPORT §11 unit 11: a record line carries the CRC-32 beside the sha"
    (is (= "x s crc32:cbf43926" (jar/crc-line "x" "s" 3421780262)))
    (is (= {:sha "s" :crc 3421780262} (get (jar/read-crc-lines "x s crc32:cbf43926\nnot a line\n") "x"))))
  (testing "a CRC is reused only for an unchanged sha; an entry with no sha is computed"
    (let [cache (jar/read-crc-lines (jar/crc-lines crc-ents))]
      (is (= 3 (count cache)))
      (is (= 3 (count (filter :crc (jar/with-cached-crcs crc-ents cache)))))
      (is (nil? (:crc (first (jar/with-cached-crcs (assoc-in crc-ents [0 :sha] "s-new") cache)))))))
  (testing "the full-set walk (sorted entries beside the cache's rows) gives the map lookup's result"
    (let [text (jar/crc-lines crc-ents)
          sorted (vec (sort-by :name crc-ents))
          changed (assoc-in sorted [1 :sha] "s-new")]
      (is (= "a/fn.wasm" (first (first (jar/crc-rows text)))))
      (is (= (jar/with-cached-crcs sorted (jar/read-crc-lines text)) (jar/with-crc-text sorted text)))
      (is (= (jar/with-cached-crcs changed (jar/read-crc-lines text)) (jar/with-crc-text changed text)))
      (is (nil? (:crc (nth (jar/with-crc-text changed text) 1))))
      (is (= 2 (count (filter :crc (jar/with-crc-text (vec (rest sorted)) text)))))
      (let [junk (str "junk\n" text "zzz not a line\n")
            added (vec (sort-by :name (conj crc-ents {:name "b0/new" :sha "s-n" :bytes "x"})))]
        (is (= (jar/with-cached-crcs sorted (jar/read-crc-lines junk)) (jar/with-crc-text sorted junk)))
        (is (= (jar/with-cached-crcs added (jar/read-crc-lines text)) (jar/with-crc-text added text)))
        (is (= 3 (count (filter :crc (jar/with-crc-text added text))))))
      (is (= (apply str (map (fn [e] (str (jar/crc-line (:name e) (:sha e) (jar/crc32 (:bytes e))) "\n"))
                             (filter :sha sorted)))
             text))))
  (testing "zip64-store's local records are zip-store's byte for byte (only the central rows' version and the ends differ)"
    (let [c (jar/zip-store crc-ents) z (jar/zip64-store crc-ents) n (count c)
          cd-off (+ (.charCodeAt c (- n 6)) (* 256 (.charCodeAt c (- n 5))))]
      (is (= (.slice c 0 cd-off) (.slice z 0 cd-off)))
      (is (= (+ (count c) 76) (count z)))))
  (testing "two cached packs are byte-identical to the uncached pack, classic and ZIP64"
    (let [once (jar/with-cached-crcs crc-ents (jar/read-crc-lines (jar/crc-lines crc-ents)))
          twice (jar/with-cached-crcs crc-ents (jar/read-crc-lines (jar/crc-lines once)))]
      (is (= (sha/hex (jar/zip-store crc-ents)) (sha/hex (jar/zip-store once)) (sha/hex (jar/zip-store twice))))
      (is (= (sha/hex (jar/zip64-store crc-ents)) (sha/hex (jar/zip64-store once)) (sha/hex (jar/zip64-store twice)))))))
