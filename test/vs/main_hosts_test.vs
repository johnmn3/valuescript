;; vs-test-timeout: 180
(ns main-hosts-test
  "vs.main's UI hosts (src/vs/main.vs, THE UI HOSTS; BUILD-CUTOVER §5a group 6): the argv each verb's host launch
   answers. The expected command lines are the ones the A/B ran against the Python hosts (wip/ui-hosts): `vs edit`'s
   three hosts as scripts/vs-wasm-leg's cli_edit execs them (6492f5bec4, 48c88443e4), the REPL's host as
   src/repl/test/pty_repl_test.py drove it, the mesh's C embedder as the mesh receipts ran it."
  (:require [clojure.test :refer [deftest is]]
            [vs.main :as main]))

(def ctx (main/context "/vs" "/w" {}))
(def aot "/vs/spike/chicory-selfhost/aot/out/vs-aot")

(deftest edit-on-the-terminal
  (is (= ["/vs/spike/chicory-selfhost/aot/out/vs-term" "--names" "/c/edit-k.names" "--dir" "/w/d::/" "/c/edit-k.wasm"
          "f.txt"]
         (main/edit-host-argv ctx {:edit "/c/edit-k.wasm" :file "/w/d/f.txt" :options {}})))
  (is (= ["/vs/spike/chicory-selfhost/aot/out/vs-term" "--names" "/c/edit-k.names" "--dir" "/w/d::/"
          "/c/edit-k.debug.wasm" "f.txt"]
         (main/edit-host-argv ctx {:edit "/c/edit-k.debug.wasm" :file "/w/d/f.txt" :options {:debug true}}))))

(deftest edit-in-the-browser
  (is (= [aot "--host" "--inherit-env" "--dir" "/::/" "/c/serve-k.wasm" "/vs/term/hosts/browser" "/c/edit-k.wasm" "0"
          "--file" "/w/d/f.txt" "--open"]
         (main/edit-host-argv ctx {:edit "/c/edit-k.wasm" :serve "/c/serve-k.wasm" :file "/w/d/f.txt"
                                   :options {:browser true}})))
  (is (= [aot "--host" "--inherit-env" "--dir" "/::/" "/c/serve-k.wasm" "/vs/term/hosts/browser" "/c/edit-k.wasm" "8000"
          "--file" "/w/d/f.txt"]
         (main/edit-host-argv ctx {:edit "/c/edit-k.wasm" :serve "/c/serve-k.wasm" :file "/w/d/f.txt"
                                   :options {:browser true :port "8000" :no-open true}}))))

(deftest edit-veils-page
  (is (= [aot "--host" "--inherit-env" "--dir" "/::/" "/c/serve-k.wasm" "/vs/term/hosts/browser" "/c/veil-page-k.wasm"
          "0" "--project" "/w/d/f.vs" "--css" "/vs/veil/src/veil/app/veil.css" "--open"]
         (main/edit-host-argv ctx {:edit "/c/veil-page-k.wasm" :serve "/c/serve-k.wasm" :file "/w/d/f.vs"
                                   :options {:dom true}}))))

(deftest the-repl
  (is (= [aot "--host" "--term" "--inherit-env" "--dir" "/::/" "/c/repl-host-k.wasm" aot "/vs/src" "--engine"
          "/c/repl-k.wasm"]
         (main/repl-host-argv ctx "/c/repl-host-k.wasm" "/c/repl-k.wasm"))))

(deftest the-mesh
  (is (= ["/vs/spike/chicory-selfhost/aot/out/vs-embed-native" "mesh" "/t/p.threads.wasm" "--workers" "4"]
         (main/mesh-host-argv ctx "embed" "/t/p.threads.wasm" 4 [])))
  (is (= ["/vs/term/hosts/c/vs-embed" "mesh" "/t/p.threads.wasm" "--workers" "2" "--" "a" "--"]
         (main/mesh-host-argv ctx "wasmtime" "/t/p.threads.wasm" 2 ["a" "--"])))
  (is (= ["node" "/vs/wasm-threads/mesh.mjs" "/t/p.threads.wasm" "--workers" "1"]
         (main/mesh-host-argv ctx "node" "/t/p.threads.wasm" 1 []))))
