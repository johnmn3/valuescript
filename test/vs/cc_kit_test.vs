;; vs-test-host: native
(ns cc-kit-test
  "THE C COMPILER AN INSTALL FETCHES (toolchain/cc-wasm/cc-wasm-boot.c THE KIT): one archive, taken by its digest. Bytes that
   are not the pin's are refused, nothing of them is unpacked or run, and the launcher says a compile is not ready."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def boot "src/engine/aot/out/cc-wasm-boot")
(def pin (if (fs/file? "toolchain/cc-wasm/pin.h") (fs/read-text "toolchain/cc-wasm/pin.h") ""))
(def here "the working directory's own name, for the programs started here: the test itself sees that directory alone, as /"
  (delay (str/trim (:out (h/proc-run ["pwd"] {:in :null :out :capture})))))
(defn- scratch [n] (h/proc-run ["mkdir" "-p" ".work"] {}) (or (fs/temp-dir ".work" n) (throw (ex-info "no scratch directory under .work" {}))))
(defn- ask [env verb]
  (let [r (h/proc-run [(str @here "/" boot) verb] {:in :null :out :capture :err :capture :env (merge {"VS_CC_WASM_NO_FETCH" nil "VS_CC_WASM" nil} env)})]
    [(:exit r) (str (:err r))]))

(deftest every-kit-is-of-the-pinned-clang
  (let [of (map second (re-seq #"#define CC_WASM_KIT_OF \"([0-9a-f]{64})\"" pin))
        modules (set (map second (re-seq #"#define CC_WASM_PIN_SHA256 \"([0-9a-f]{64})\"" pin)))]
    (is (= 2 (count of)) "linux-x86_64 and darwin-aarch64")
    (is (every? modules of) "a kit is precompiled from a module this file pins")))

;; A release may go out with no kit published, and then says so: "none". Empty is neither, and check-pin.sh refuses it.
(deftest a-pin-names-a-commit-or-says-none
  (let [[_ commit] (re-find #"#define CC_WASM_KIT_COMMIT \"([^\"]*)\"" pin)]
    (is (re-matches #"none|[0-9a-f]{40}" (str commit)))
    (when (and (= "none" commit) (fs/file? boot))
      (let [d (scratch "vs-cc-none")
            env {"XDG_CACHE_HOME" (str @here "/" d) "VS_CC_WASM_URL" nil}]
        (is (= [4 ""] (ask (assoc env "WASMTIME_BIN" "/nowhere/wasmtime") "--ready")) "nothing here compiles clang, and nothing is fetched")
        (is (= [4 ""] (ask (assoc env "WASMTIME_BIN" "/nowhere/wasmtime") "--prepare")))
        (is (= [3 ""] (ask (assoc env "WASMTIME_BIN" (str @here "/" boot)) "--ready")) "a program to compile it with: here, once")
        (is (= [] (vec (or (fs/list-names (str d "/vs/cc-wasm")) []))) "asked, not done")
        (fs/rm-rf d)))))

(deftest other-bytes-are-refused
  (if-not (fs/file? boot)
    (is true "no engine in this tree: nothing to run")
    (let [d (scratch "vs-cc-kit")
          cache (str d "/cache") url (str d "/files")
          env {"XDG_CACHE_HOME" (str @here "/" cache) "VS_CC_WASM_URL" (str "file://" @here "/" url)}
          kits (fn [] (vec (filter (fn [n] (str/starts-with? n "clang-kit")) (or (fs/list-names (str cache "/vs/cc-wasm")) []))))]
      (h/proc-run ["mkdir" "-p" url] {})
      (let [[ready] (ask env "--ready")]
        (if (#{3 4} ready)
          (is true "no kit for this host: clang is compiled here")
          (do
            (is (= 1 ready) "to be fetched")
            (doseq [stem ["clang-kit-linux-x86_64" "clang-kit-darwin-aarch64"] ext ["zst" "xz"] part ["" "-p1of2" "-p2of2"]]
              (h/proc-run ["cp" "README.md" (str url "/" stem part ".tar." ext)] {}))
            (let [[rc err] (ask env "--prepare")]
              (is (= 1 rc))
              (is (str/includes? err ", pinned ") err))
            (is (= [] (kits)) "nothing of it is left")
            (is (= 1 (first (ask env "--ready"))))
            (testing "with fetching forbidden there is nothing to wait for"
              (is (#{3 4} (first (ask (assoc env "VS_CC_WASM_NO_FETCH" "1") "--prepare")))))))
        (fs/rm-rf d)))))
