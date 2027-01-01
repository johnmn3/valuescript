(ns release-store-test
  "The release's blob store over a git branch (vs.main.relstore): which blobs a release names, and what git is told of a CI
   token. The fetch and the push themselves run git, which `vs test` serves no program; they were compared with the bash
   toolchain/release-store it replaced on one repository, 14 cases (the commit that puts the front on it names them)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]
            [vs.main.relstore :as rs]))

(defn- h [c] (apply str (repeat 64 c)))

(def man (str "{:release \"1.0.0\"\n :pair {:sha256 \"" (h "e") "\"}\n :base {:jar \"b\" :sha256 \"" (h "c") "\"}\n"
              " :chain [{:sha256 \"" (h "a") "\" :native {\"h\" {:sha256 \"" (h "b") "\"}}} {:sha256 \"" (h "a") "\"} {:sha256 \"" (h "e") "\"}\n"
              "         {:sha256 \"" (h "Z") "\"} {:sha256 \"abc\"}]}\n"))

(deftest the-blobs-a-release-names
  (testing "sorted, each once; the pair's sha is no blob, wherever it stands; what is no sha256 is none"
    (is (= [(h "a") (h "b") (h "c")] (rs/blobs man nil))))
  (testing "the pinned release tool is one"
    (is (= [(h "a") (h "b") (h "c") (h "d")] (rs/blobs man (str "source " (h "f") "\nwasm " (h "d") " 1234\n")))))
  (testing "a release that names none" (is (= [] (rs/blobs "{}" "source x\n")))))

(deftest the-front-runs-no-shell-for-its-store
  (let [t (slurp "src/vs/main/run.vs")]
    (is (str/includes? t "(relstore/run verb "))
    (is (not (str/includes? t "toolchain/release-store")) "vs release push and pull, vs hydrate and the pinned tool's fetch ran bash until 2026-12-26")))

(deftest a-tree-without-its-two-files-is-refused-before-git-runs
  (let [d ".work/release-store-test" store (str d "/store")]
    (fs/rm-rf d) (fs/mkdirs (str d "/release")) (fs/mkdirs (str d "/toolchain"))
    (is (= [1 "" (str "release-store: no " d "/release/RELEASE.edn\n")] (rs/run "pull" d store "no-remote" nil)))
    (is (true? (fs/write-file (str d "/release/RELEASE.edn") man)))
    (testing "the bash it replaced stopped here too, with exit 1 and no word"
      (is (= [1 "" (str "release-store: no " d "/toolchain/release.pin\n")] (rs/run "pull" d store "no-remote" nil)))
      (is (= [1 "" (str "release-store: no " d "/toolchain/release.pin\n")] (rs/run "push" d store "no-remote" nil))))
    (is (not (fs/directory? store)) "nothing was made")
    (fs/rm-rf d)))

(deftest base64-text
  (is (= ["" "Zg==" "Zm8=" "Zm9v" "Zm9vYg==" "Zm9vYmE=" "Zm9vYmFy"] (mapv rs/base64 ["" "f" "fo" "foo" "foob" "fooba" "foobar"]))))

(deftest the-token-goes-to-github-over-https-only
  (is (= {} (rs/auth-env "https://github.com/a/b" nil)))
  (is (= {} (rs/auth-env "https://github.com/a/b" "")))
  (is (= {} (rs/auth-env "https://example.com/a/b" "t")))
  (is (= {} (rs/auth-env "/a/local/repository" "t")))
  (is (= "AUTHORIZATION: basic eC1hY2Nlc3MtdG9rZW46dA==" (get (rs/auth-env "https://github.com/a/b" "t") "GIT_CONFIG_VALUE_0"))))
