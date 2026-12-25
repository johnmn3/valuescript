(ns boot-snapshot
  "THE BOOT SNAPSHOT past the libraries' forms (boot.vs `boot <n>`; vs-embed-native-mesh.c mrun_main). Each program of src/
   requires one library of src/snap/ and runs three times: the first run boots and may keep a snapshot, the later ones start
   from it. A library's forms run once and every launch answers what a boot without a snapshot answers. A form that needs the
   host afresh (random bytes, a print) ends the snapshot before it: the forms before it still start from the snapshot. A file
   a library read is asked again: unchanged, the snapshot serves; changed, the launch boots and reads it.

     vs compile boot_snapshot.vs -o t.wasm && vs-aot --host --inherit-env --dir /::/ t.wasm <vs> <this folder> <an empty folder>

   The programs run from a copy in the empty folder, and in it: a program under `vs run` reaches the folder it was started in,
   as `/`, and the test writes the file one of them reads.

   Prints `HOST-TEST: boot-snapshot checks=N pass=P fail=F`; exit 0 only at F = 0 and N > 0.
   MEASURED before (pair 7f39dc69ba6be0c3): the snapshot was cut before the first form, so usermanager-example's every launch
   built clout.core's grammar again."
  (:require [vs.host :as host]
            [clojure.string :as str]))

(let [[vs dir tmp] *command-line-args*
      names ["plain" "rand" "says" "task" "env" "file"]
      _ (doseq [n names f [(str "use_" n ".vs") (str "snap/" n ".vs")] :let [to (java.io.File. (str tmp "/src/" f))]]
          (.mkdirs (.getParentFile to))
          (spit to (slurp (str dir "/src/" f))))
      run (fn [n env]
            (let [r (host/proc-run [vs "run" (str tmp "/src/use_" n ".vs")]
                                   {:cwd (str tmp "/src") :in :null :out :capture :err :capture :env (merge {"VS_MESH_STATS" "1"} env)})]
              {:out (str/trim (or (:out r) "")) :err (or (:err r) "")
               :mapped (boolean (re-find #"snap-map [0-9]+\.[0-9]+ ms" (or (:err r) "")))}))
      thrice (fn [n] (vec (repeatedly 3 (fn [] (run n {})))))
      plain (thrice "plain") other (run "plain" {"SNAP_UNREAD" "1"}) rand3 (thrice "rand") says (thrice "says") task (thrice "task")
      env [(run "env" {"SNAP_GIVEN" "a"}) (run "env" {"SNAP_GIVEN" "a"}) (run "env" {"SNAP_GIVEN" "b"}) (run "env" {"SNAP_GIVEN" "a"})]
      file (str tmp "/src/snap-file.txt")
      reads (fn [text] (if text (spit file text) (.delete (java.io.File. file))) (run "file" {"SNAP_FILE" "/snap-file.txt"}))
      files [(reads nil) (reads nil) (reads "one") (run "file" {"SNAP_FILE" "/snap-file.txt"}) (reads "two") (reads nil)]
      settled (fn [n] (loop [k 0] (let [r (run n {})] (if (or (:mapped r) (= k 20)) r (do (Thread/sleep 500) (recur (inc k)))))))
      rand4 (settled "rand") says4 (settled "says")
      outs (fn [rs] (mapv :out rs))
      checks [["a library's state is its load's, once, each launch" (= (outs plain) (vec (repeat 3 ":plain 2 3996001"))) (outs plain)]
              ["a launch starts from the snapshot" (:mapped (last plain)) (:err (last plain))]
              ["a variable no library read keeps the snapshot" (and (:mapped other) (= (:out other) (:out (first plain)))) [(:out other) (:err other)]]
              ["an environment a library read is this launch's" (= (outs env) [":env a" ":env a" ":env b" ":env a"]) (outs env)]
              ["random bytes drawn at load are drawn each launch" (= 4 (count (set (outs (conj rand3 rand4))))) (outs (conj rand3 rand4))]
              ["the forms around them run once" (every? (fn [o] (str/starts-with? o ":rand 2002 ")) (outs (conj rand3 rand4))) (outs (conj rand3 rand4))]
              ["the forms before them come from the snapshot" (and (:mapped rand4) (:mapped says4)) [(:err rand4) (:err says4)]]
              ["a file read at load is this launch's" (= (outs files) [":file none" ":file none" ":file one" ":file one" ":file two" ":file none"]) (outs files)]
              ["an unchanged file keeps the snapshot" (and (:mapped (nth files 1)) (:mapped (nth files 3))) [(:err (nth files 1)) (:err (nth files 3))]]
              ["what a library prints comes once from a snapshot too" (= (:out says4) "loading says\n:says") (:out says4)]
              ["what a library prints at load is printed each launch" (= (outs says) (vec (repeat 3 "loading says\n:says"))) (outs says)]
              ["a task a library ran at load, and one after it" (= (outs task) (vec (repeat 3 ":task 499500 499501"))) (outs task)]]
      p (count (filter second checks))]
  (doseq [[n ok got] checks :when (not ok)] (println "FAIL" n "got" (pr-str got)))
  (println (str "HOST-TEST: boot-snapshot checks=" (count checks) " pass=" p " fail=" (- (count checks) p)))
  (System/exit (if (= p (count checks)) 0 1)))
