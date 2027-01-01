;; vs-test-timeout: 180
(ns image-jar-verdict-test
  "Release gate G7 (docs/release-model-PLAN.md §11.2): an image jar must never claim an EMPTY verdict.
   The image-runner spike (docs/image-runner/image_jar.vs) wrote `{:vs #{}}` into every caps.edn it packed —
   a set nothing proved, which build-model/jar-leaf then took as a leaf fact of 'reaches no capability'. Since release
   gate G8 jar-leaf takes a jar's proof and no caps.edn at all.
   Three holds:
   1. the spike no longer writes an empty (or any) proven set: its jars say :caps :unproven, which jar-leaf refuses;
   2. no shipped path (bin, scripts, src, toolchain, release, bazel, build, .github, the root config files)
      names the spike's namespace or runs its file, and no shipped source writes `{:vs #{}}` into a caps manifest;
   3. every image jar the shipped release tool writes (src/vs/toolchain/release.vs) carries a :cap-verdict."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.session :as session]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

;; the tree root as this process sees it: relative to the cwd, or preopened as /
(def ^:private root (if (session/dir? "src/vs") "" "/"))

(defn- slurp-at [rel] (slurp (str root rel)))

(def ^:private text-ext #{"vs" "cljc" "clj" "edn" "bzl" "bazel" "yml" "yaml" "sh" "mjs" "js" "c" "h" "json" "cmd"})

(defn- ext [n]
  (let [i (str/last-index-of n ".")] (if (and i (> i 0)) (subs n (inc i)) "")))

(defn- text-file? [rel n]
  (let [e (ext n)]
    (or (contains? text-ext e)
        (and (= e "") (or (str/starts-with? rel "bin/") (str/starts-with? rel "scripts/"))))))

(defn- walk [rel]
  (let [full (str root rel)]
    (cond
      (session/dir? full) (mapcat (fn [n] (walk (str rel "/" n))) (sort (session/list-dir full)))
      (and (session/exists? full) (text-file? rel (subs rel (inc (or (str/last-index-of rel "/") -1))))) [rel]
      :else [])))

(def ^:private shipped-roots ["bin" "scripts" "src" "toolchain" "release" "bazel" "build" ".github"])
(def ^:private shipped-root-files ["bb.edn" "deps.edn" "package.json" "bazel.vs.edn"])

(def ^:private shipped-files
  (vec (concat (mapcat walk shipped-roots)
               (filter (fn [f] (session/exists? (str root f))) shipped-root-files))))

(def ^:private shipped-texts (into {} (map (fn [f] [f (slurp-at f)]) shipped-files)))

(defn- occurrences [s sub]
  (loop [from 0 acc []]
    (let [i (str/index-of s sub from)]
      (if (nil? i) acc (recur (+ i (count sub)) (conj acc i))))))

(def ^:private spike "docs/image-runner/image_jar.vs")

;; the two shipped sources whose docstrings say where their code was promoted from — prose, never a require or a run
(def ^:private prose-mentions #{"src/vs/toolchain/build_jar.vs" "src/vs/toolchain/release.vs"})

(deftest spike-writes-no-empty-verdict
  (let [text (slurp-at spike)]
    (testing "the spike packs no {:vs #{}} claim"
      (is (= [] (occurrences text "{:vs #{}}"))))
    (testing "every caps manifest it packs is the unproven one"
      (is (= [] (occurrences text "jar/caps-manifest")))
      (is (= 5 (count (occurrences text "jar/unproven-caps-manifest")))))))

(deftest unproven-manifest-is-refused-by-consumers
  (let [m (jar/unproven-caps-manifest "//image:delta")
        bytes (jar/caps-bytes m)
        back (read-string bytes)]
    (testing "the manifest names no proven set and no aggregate world"
      (is (= :unproven (:caps back)))
      (is (not (contains? back :aggregate-world)))
      (is (= "//image:delta" (:label back))))
    (testing "build-model/jar-leaf takes no caps.edn as a leaf fact (G8): not this one, and not the old empty claim"
      (doseq [m0 [back (jar/caps-manifest "//image:delta" "vs.image" {:vs #{}})]]
        (let [e (thrown #(model/jar-leaf m0 "00"))]
          (is (some? e))
          (is (= :build-model/unproven-jar (:type (ex-data e))))
          (is (has-sub (ex-message e) "is not a leaf fact")))))
    (testing "a proof that carries :unproven for its sets is refused with the bad-jar-caps type"
      (let [e (thrown #(model/jar-leaf {:label "//image:delta" :caps (:caps back) :sha256 (apply str (repeat 64 "0"))
                                        :cap-verdict {:ok true :records 0 :modules 0}}))]
        (is (some? e))
        (is (= :build-model/bad-jar-caps (:type (ex-data e))))
        (is (has-sub (ex-message e) "carries no per-sister :caps map"))))))

(deftest no-shipped-path-reaches-the-spike
  (is (> (count shipped-files) 200))
  (testing "no shipped file names the spike's namespace"
    (is (= [] (vec (filter (fn [f] (has-sub (get shipped-texts f) "vs.spike.image-jar")) shipped-files)))))
  (testing "no shipped file but the two docstring mentions names its file"
    (is (= [] (vec (remove prose-mentions
                           (filter (fn [f] (has-sub (get shipped-texts f) "image_jar.vs")) shipped-files))))))
  (testing "no shipped source writes an empty verdict into a caps manifest"
    (is (= [] (vec (filter (fn [f] (has-sub (get shipped-texts f) "\"vs.image\" {:vs #{}}")) shipped-files))))))

(deftest shipped-image-jars-carry-a-verdict
  (let [text (get shipped-texts "src/vs/toolchain/release.vs")
        sites (occurrences text "(jar/caps-manifest \"image:")]
    (is (>= (count sites) 2))
    (doseq [i sites]
      (is (has-sub (subs text i (min (count text) (+ i 700))) ":cap-verdict")))))
