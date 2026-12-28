(ns cut-test
  "vs.main.cut: which files each of several sessions compiles, and how many sessions there are"
  (:require [clojure.test :refer [deftest is run-tests]]
            [vs.main.cut :as cut]
            [vs.toolchain.session :as ses]))

;; two libraries of one size that know nothing of each other, a macro file, and the program that needs all three
(def files ["base" "a1" "a2" "b1" "b2" "mac" "app"])
(def requires {"a1" ["base"] "a2" ["a1"] "b1" [] "b2" ["b1"] "mac" [] "app" ["a2" "b2" "mac"]})
(def macros {"app" ["mac"]})
(def size {"base" 10 "a1" 400 "a2" 400 "b1" 400 "b2" 400 "mac" 10 "app" 10})

(defn closed? [c]
  (every? (fn [s] (every? (fn [f] (every? (set s) (get requires f))) s)) (cons (:first c) (:others c))))

(deftest every-set-has-what-its-files-require
  (doseq [n [2 3]]
    (let [c (cut/cut n files requires macros size 5)]
      (when c
        (is (closed? c))
        (is (= (set files) (set (concat (:first c) (apply concat (:others c)) (:rest c)))))))))

(deftest two-libraries-are-two-sessions-work
  (let [c (cut/cut 2 files requires macros size 5)]
    (is (= ["app"] (:rest c)))
    (is (some #{"mac"} (:first c)))
    (is (= #{#{"base" "a1" "a2"} #{"b1" "b2"}} (set (map (fn [s] (disj (set s) "mac")) (cons (:first c) (:others c))))))))

;; next.jdbc.sql is loaded before next.jdbc, whose functions' types its calls take
(deftest a-file-loaded-later-is-required-too
  (is (= {"sql" #{"sql" "jdbc" "opts"} "opts" #{"opts"} "jdbc" #{"jdbc" "opts"} "app" #{"app" "sql" "jdbc" "opts"}}
         (cut/closures ["sql" "opts" "jdbc" "app"] {"sql" ["jdbc"] "jdbc" ["opts"] "app" ["sql"]})))
  (is (= {"a" #{"a" "b"} "b" #{"a" "b"}} (cut/closures ["a" "b"] {"a" ["b"] "b" ["a"]}))))

(deftest no-cut-where-one-session-is-as-fast
  (is (nil? (cut/cut 2 ["app"] {} {} {"app" 100} 5)))
  (is (nil? (cut/cut 2 ["a" "b" "app"] {"b" ["a"] "app" ["b"]} {} {"a" 100 "b" 100 "app" 10} 5)))
  (is (nil? (cut/cut 2 files requires macros size 5000))))

(deftest sessions-by-cores-and-memory
  (is (= [3 2 1 1 2 1 1] (mapv (fn [[c m]] (cut/sessions c m)) [[4 8336] [4 4500] [4 3000] [2 9000] [3 9000] [8 nil] [1 9000]]))))

(deftest what-a-mac-has-left
  (is (= 4096 (cut/mac-free-mb (str "Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages free:                               65536.\n"
                                    "Pages active:                            300000.\nPages inactive:                          131072.\nPages speculative:                        65536.\n"
                                    "Pages throttled:                              0.\nPages wired down:                         90000.\n"))))
  (is (nil? (cut/mac-free-mb nil)))
  (is (nil? (cut/mac-free-mb "vm_stat: no such command\n"))))

(deftest a-container-s-cores
  (let [in (fn [files] (fn [p] (get files p)))]
    (is (= 8 (cut/cores 8 (in {}))))
    (is (= 1 (cut/cores nil (in {}))))
    (is (= 8 (cut/cores 8 (in {"/proc/self/cgroup" "0::/a/b\n" "/sys/fs/cgroup/a/b/cpu.max" "max 100000\n"}))))
    (is (= 2 (cut/cores 8 (in {"/proc/self/cgroup" "0::/a/b\n" "/sys/fs/cgroup/a/b/cpu.max" "max 100000\n" "/sys/fs/cgroup/a/cpu.max" "150000 100000\n"}))))
    (is (= 2 (cut/cores 8 (in {"/proc/self/cgroup" "0::/\n" "/sys/fs/cgroup/cpu.max" "200000 100000\n"}))))
    (is (= 3 (cut/cores 8 (in {"/proc/self/cgroup" "4:cpu,cpuacct:/d\n" "/sys/fs/cgroup/cpu/d/cpu.cfs_quota_us" "300000\n" "/sys/fs/cgroup/cpu/d/cpu.cfs_period_us" "100000\n"}))))
    (is (= 8 (cut/cores 8 (in {"/proc/self/cgroup" "4:cpu,cpuacct:/d\n" "/sys/fs/cgroup/cpu/d/cpu.cfs_quota_us" "-1\n" "/sys/fs/cgroup/cpu/d/cpu.cfs_period_us" "100000\n"}))))))

(deftest a-session-s-requests-in-parts-are-the-whole-s
  (let [a [[:inst "x.vsrb"] [:file "a.clj" "(ns a)" "a.clj"]] b [[:inst "y.vsrb"] [:file "b.clj" "(ns b)" "b.clj"]]
        whole (ses/run-requests (into a b)) p (ses/run-requests a nil false) q (ses/run-requests b p true)]
    (is (= (:stream whole) (str (:stream p) (:stream q))))
    (is (= (dissoc whole :stream) (dissoc q :stream)))))

(run-tests)
