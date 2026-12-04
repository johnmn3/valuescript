(ns main-fs-move-test
  "vs.main.fs/move-file: `mv` for one file — a rename, else (another file system: EXDEV) the bytes copied and the source
   unlinked. `vs compile -o <dest>` moves its module out of the scratch directory with it. MEASURED before
   (release/r2-dev-loop b34ab30e7e, 2026-11-30 11:05 AM ET): TMPDIR on /workspace, ~/.cache another mount — the native
   front's `vs compile src/repl/repl.vs -o ~/.cache/vs-term/repl-<key>.wasm` (what src/repl/vs-repl and vs-nrepl run) ended
   `compile: cannot write …`, rc 1; the bash leg's mv copied. The cross-device case is driven through move-file-with's
   rename seam (a guest sees one preopen, so no rename here crosses a mount)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]))

(def root "/.vs-src-test/fs-move")

(def payload (str "\u0000asm\u0001" (apply str (repeat 300 "wasm-bytes "))))

(defn- fresh! [] (fs/rm-rf root) (fs/mkdirs root))

(deftest move-file-renames
  (fresh!)
  (is (fs/write-file (str root "/a.wasm") payload))
  (is (true? (fs/move-file (str root "/a.wasm") (str root "/b.wasm"))))
  (is (not (fs/file? (str root "/a.wasm"))))
  (is (= payload (fs/read-text (str root "/b.wasm")))))

(deftest move-file-copies-when-rename-fails
  (fresh!)
  (is (fs/write-file (str root "/a.wasm") payload))
  (testing "rename refused (EXDEV): the bytes copied, the source gone"
    (is (true? (fs/move-file-with (fn [_ _] false) (str root "/a.wasm") (str root "/c.wasm"))))
    (is (not (fs/file? (str root "/a.wasm"))))
    (is (= payload (fs/read-text (str root "/c.wasm")))))
  (testing "no source: nothing moved"
    (is (not (fs/move-file-with (fn [_ _] false) (str root "/none.wasm") (str root "/d.wasm"))))
    (is (not (fs/file? (str root "/d.wasm")))))
  (fs/rm-rf root))
