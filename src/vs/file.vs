(ns vs.file
  "Read and write a program's files: the file capability of a program the artifact compiles and links
   (vs/docs/abi.md).

   A file's contents are a string holding its bytes unchanged: `vs.core/byte-count` is the byte count,
   `(.charCodeAt s i)` is byte i (0-255), `vs.core/byte-subs` slices bytes and `str` joins them unchanged, so a
   file read and written back is the same file byte for byte (`count` and `subs` count characters). A path resolves in the program's first preopened
   directory (`wasmtime run --dir <d>::/`), a leading `/` stripped. The arguments a program is run with are
   `*command-line-args*`.

   A file that cannot be read or written (missing, a directory, outside the preopen, no preopen, a path that
   is not a string) throws `(ex-info (str \"read-file: cannot read \" path) {:path path})`, or the
   `write-file: cannot write` one, never a trap. The rest of the file system is Clojure's spelling over the
   program runtime's `wasi/path-*` arms (vs/docs/abi.md §A program's files): `(java.io.File. p)`'s exists, isFile,
   isDirectory, length, list, mkdir, delete, renameTo …, and `(spit p x :append true)` /
   `(slurp p :encoding \"UTF-8\")`. There is no seeking, network or process spawning here.")

(defn read-file
  "The bytes of the file at `path`, as a string holding them unchanged."
  [path]
  (try (slurp path)
       (catch Exception e
         (throw (ex-info (str "read-file: cannot read " path) {:path path})))))

(defn write-file
  "Writes the string `bytes` to the file at `path` byte for byte, creating or truncating it. nil."
  [path bytes]
  (try (spit path bytes)
       (catch Exception e
         (throw (ex-info (str "write-file: cannot write " path) {:path path}))))
  nil)
