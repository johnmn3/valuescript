(ns museum-test
  "Suite for vs.toolchain.museum, the pure half of toolchain/museum.vs (test/perf/museum's runner in the language): gen.py's
   LCG and words against the exact sequence (x_{i+1} = (x_i * 1103515245 + 12345) mod 2^31, from seed 1, worked in
   64-bit integers), the inputs' bytes pinned once their probes' hashes matched refs.tsv (the JVM reference over
   gen.py's files), harness.sh's hash and #museum meta, run.sh's row (a CP18 row of results.tsv rebuilt), the ET stamp
   across both DST edges, the manifest and refs readers, the mode table and render.py's board."
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.toolchain.museum :as m]))

(deftest lcg-sequence
  (testing "the exact sequence from seed 1 (draws mod 3 and mod 16 of x >> 8)"
    (let [r (m/lcg 1)]
      (is (= 2 (m/draw! r 3)))
      (is (= 1103527590 (aget r 0)))
      (is (= 0 (m/draw! r 16)))
      (is (= 377401575 (aget r 0)))
      (is (= 4 (m/draw! r 16)))
      (is (= 662824084 (aget r 0)))
      (is (= 11 (m/draw! r 16)))
      (is (= 1147902781 (aget r 0)))
      (is (= 15 (m/draw! r 16)))
      (is (= 2035015474 (aget r 0)))))
  (testing "a product past 2^60 stays exact: x near 2^31"
    (let [r (m/lcg 2147483000)]
      (m/draw! r 2)
      (is (= 34188369 (aget r 0))))))

(deftest words
  (let [r (m/lcg 1)]
    (is (= "kasuhoyo" (m/word r 2 4)))
    (is (= "vofibe" (m/word r 2 4)))
    (is (= "misu" (m/word r 2 4))))
  (let [t (m/tables (m/lcg 1))]
    (is (= 400 (count (:stations t))))
    (is (= "Kasuhoyo" (first (:stations t))))
    (is (= 250 (count (:products t))))
    (is (= 120 (count (:paths t))))
    (is (str/starts-with? (first (:paths t)) "/"))
    (is (= 3000 (count (:vocab t))))))

(deftest gen-shapes
  (is (nil? (m/gen "nope" 3)))
  (is (= "" (m/gen "brc" 0)))
  (doseq [[kind re] [["brc" #"^[A-Z][a-z]+;-?[0-9]+\.[0-9]$"]
                     ["sales" #"^(north|south|east|west|central|islands),[a-z]+,[0-9]+,[0-9]+$"]
                     ["log" #"^10\.[0-9]+\.[0-9]+\.[0-9]+ - - \[24/Nov/2026:[0-9]{2}:[0-9]{2}:[0-9]{2}\] \"(GET|POST|PUT) /[a-z]+/[a-z]+ HTTP/1\.1\" [0-9]{3} [0-9]+$"]
                     ["words" #"^[a-z]+( [a-z]+){3,15}$"]]]
    (let [s (m/gen kind 200) ls (str/split-lines s)]
      (is (= 200 (count ls)) kind)
      (is (str/ends-with? s "\n") kind)
      (is (every? (fn [l] (re-find re l)) ls) kind))))

(def pins
  ;; the first 16 hex of the sha256 of (gen kind n), recorded from the tool on 2026-11-30 after every probe reading that
  ;; kind hashed equal to refs.tsv at size s (the inputs are gen.py's)
  ;; (n = 1000: the first 1000 lines of each 20000-line file whose probes matched; the generator is a prefix of itself)
  {["brc" 1000] "1b4a1c40c6bf79cb" ["sales" 1000] "d21fb7b18d7fb58d" ["log" 1000] "c08273fe0a3290f2" ["words" 1000] "c928f145d372acdc"})

(deftest gen-pins
  (doseq [[[kind n] h] pins]
    (is (= h (m/hash16 (m/gen kind n))) (str kind " " n))))

(deftest hash-and-meta
  (testing "grep -v '^#museum': kept lines each with a newline, a last line without one too"
    (is (= "a\nb\n" (m/hashed-bytes "a\n#museum units 1 allocs 2 ns 3\nb" nil)))
    (is (= "a\n" (m/hashed-bytes "#museum x\na\n" nil)))
    (is (= "" (m/hashed-bytes "" nil)))
    (is (= "a\nOUT" (m/hashed-bytes "a\n#museum u\n" "OUT")))
    (is (= " #museum stays\n" (m/hashed-bytes " #museum stays\n" nil))))
  (testing "the hash: sha256's first 16 hex"
    (is (= "e3b0c44298fc1c14" (m/probe-hash "" nil)))
    (is (= "ba7816bf8f01cfea" (m/hash16 "abc")))
    (is (= (m/hash16 "x\nOUT") (m/probe-hash "x\n#museum units 1 allocs 2 ns 3\n" "OUT"))))
  (testing "set -- $meta: $3 units, $5 allocs, $7 ns; the last #museum line; 0 for a missing field"
    (is (= {:units "20000" :allocs "710398" :ns "668519623"}
           (m/meta-of "stations= 181\n#museum units 1 allocs 1 ns 1\n#museum units 20000 allocs 710398 ns 668519623\n")))
    (is (= {:units "5" :allocs "0" :ns "0"} (m/meta-of "#museum units 5\n")))
    (is (nil? (m/meta-of "no meta\n")))))

(deftest ok
  (is (= "fail" (m/ok-of 1 "abc" "abc")))
  (is (= "noref" (m/ok-of 0 nil "abc")))
  (is (= "yes" (m/ok-of 0 "abc" "abc")))
  (is (= "NO" (m/ok-of 0 "abc" "abd"))))

(deftest per-unit
  (is (= "35.52" (m/per-unit "710397" "20000" 2)))
  (is (= "42.47" (m/per-unit "849416" "20000" 2)))
  (is (= "33426" (m/per-unit "668519623" "20000" 0)))
  (is (= "0.00" (m/per-unit "0" "100000" 2)))
  (is (= "-" (m/per-unit "5" "0" 2)))
  (is (= "-" (m/per-unit "5" "x" 0)))
  (testing "an exact half rounds to even, as glibc's printf of an exactly representable tie"
    (is (= "0.12" (m/per-unit "1" "8" 2)))
    (is (= "0.38" (m/per-unit "3" "8" 2)))
    (is (= "2" (m/per-unit "5" "2" 0)))
    (is (= "4" (m/per-unit "7" "2" 0)))))

(deftest calm
  (is (m/calm? "2.99"))
  (is (m/calm? "0.00"))
  (is (not (m/calm? "3.00")))
  (is (not (m/calm? "15.10")))
  (is (not (m/calm? "-"))))

(deftest rows
  (testing "a CP18 row of results.tsv, rebuilt"
    (is (= "a1e26109de831770\t2026-11-24 02:15:23 PM ET\tbrc_plain\ts\t20000\tVS_F6=0\t1\tyes\tdae15b5a9f705e97\t849416\t20000\t42.47\t42629\t3.59\tno\t0\n"
           (m/row {:builder "a1e26109de831770" :date "2026-11-24 02:15:23 PM ET" :id "brc_plain" :sz "s" :n "20000"
                   :switches "VS_F6=0" :workers 1 :ok "yes" :hash "dae15b5a9f705e97" :allocs "849416" :units "20000"
                   :ns "852580000" :load1 "3.59" :rc 0}))))
  (testing "switches' spaces as commas"
    (is (str/includes? (m/row {:builder "b" :date "d" :id "i" :sz "m" :n "1" :switches "VS_F6=0 VS_PAR=0" :workers 1 :ok "yes"
                               :hash "h" :allocs "1" :units "1" :ns "1" :load1 "1.0" :rc 0})
                       "\tVS_F6=0,VS_PAR=0\t")))
  (is (str/starts-with? m/results-header "# builder\tdate_et\tprobe\tsize\tn\tswitches\tworkers\thash_ok\thash\tallocs"))
  (is (= 16 (count (str/split (str/trim m/results-header) #"\t")))))

(deftest stamps
  (is (= "2026-11-24 02:15:23 PM ET" (m/stamp 1795547723000)))
  (is (= "2026-07-04 09:05:07 AM ET" (m/stamp 1783170307000)))
  (is (= "2026-03-08 01:59:59 AM ET" (m/stamp 1772953199000)))
  (is (= "2026-03-08 03:00:00 AM ET" (m/stamp 1772953200000)))
  (is (= [1970 1 1] (m/civil 0))))

(def manifest
  (str "# id\tcategory\tfile\tmode\tinput\tn_s\tn_m\tlanes\n"
       "brc_plain\tc01-group-fold\tc01-group-fold/brc_plain.vs\tdisk\tbrc\t20000\t100000\tpar,zh,sbv\n"
       "lines_to_sink\tc03-disk-to-socket\tc03-disk-to-socket/lines_to_sink.vs\td2s\twords\t20000\t100000\tfl\n"
       "event_writes\tc21-socket-event-lines\tc21-socket-event-lines/event_writes.vs\ta2s\t-\t2000\t20000\t-\n"))

(def refs
  (str "# id\tsize\tn\thash\tengine\tdate\n"
       "brc_plain\ts\t20000\tdae15b5a9f705e97\tjvm-clojure\t2026-11-24 02:10:21 PM ET\n"
       "brc_plain\tm\t100000\t5adae20359009399\tjvm-clojure\t2026-11-24 02:10:22 PM ET\n"
       "brc_plain\ts\t20000\t0000000000000000\tjvm-clojure\t2026-11-25 02:10:21 PM ET\n"))

(deftest manifest-and-refs
  (is (= 3 (count (m/manifest-rows manifest "."))))
  (is (= ["lines_to_sink" "event_writes"] (mapv first (m/manifest-rows manifest "_(to|writes)"))))
  (is (= ["brc_plain"] (mapv first (m/manifest-rows manifest "^brc_plain$"))))
  (is (= "100000" (m/size-n (first (m/manifest-rows manifest ".")) "m")))
  (is (= "20000" (m/size-n (first (m/manifest-rows manifest ".")) "s")))
  (testing "the last row with this id, size and n"
    (is (= "0000000000000000" (m/ref-of refs "brc_plain" "s" "20000")))
    (is (= "5adae20359009399" (m/ref-of refs "brc_plain" "m" 100000)))
    (is (nil? (m/ref-of refs "brc_plain" "m" "20000")))
    (is (nil? (m/ref-of refs "nope" "s" "20000")))))

(deftest modes
  (is (= ["7"] (m/probe-args "run" 7 nil nil nil)))
  (is (= ["in.txt"] (m/probe-args "disk" 7 "in.txt" nil nil)))
  (is (= ["in.txt" "out-t.txt"] (m/probe-args "d2d" 7 "in.txt" "out-t.txt" nil)))
  (is (= ["in.txt" "4242"] (m/probe-args "d2s" 7 "in.txt" "sink-t.txt" 4242)))
  (is (= ["4242" "out-t.txt"] (m/probe-args "s2d" 7 "in.txt" "out-t.txt" 4242)))
  (is (= ["7" "4242"] (m/probe-args "a2s" 7 nil "sink-t.txt" 4242)))
  (is (nil? (m/probe-args "bogus" 7 nil nil nil)))
  (is (= "out-t.txt" (m/out-name "d2d" "t")))
  (is (= "out-t.txt" (m/out-name "s2d" "t")))
  (is (= "sink-t.txt" (m/out-name "d2s" "t")))
  (is (= "sink-t.txt" (m/out-name "a2s" "t")))
  (is (nil? (m/out-name "disk" "t")))
  (is (= :sink (m/peer-mode "d2s")))
  (is (= :sink (m/peer-mode "a2s")))
  (is (= :source (m/peer-mode "s2d")))
  (is (nil? (m/peer-mode "d2d")))
  (is (m/socket-mode? "a2s"))
  (is (not (m/socket-mode? "run"))))

(deftest switches-and-workers
  (is (= [["VS_F6=0"] []] (m/switch-sets "par,zh,sbv" false (fn [_] true))))
  (is (= [["VS_F6=0" "VS_F6=0 VS_PAR=0" "VS_F6=0 VS_PAR=1" "VS_F6=0 VS_SBV=0" "VS_F6=0 VS_SBV=1"] ["VS_ZH"]]
         (m/switch-sets "par,zh,sbv" true (fn [s] (not= s "VS_ZH")))))
  (is (= [["VS_F6=0"] []] (m/switch-sets "fl" true (fn [_] true))))
  (is (m/runs-at? 1 "-" "a2s"))
  (is (m/runs-at? 4 "par,zh" "disk"))
  (is (not (m/runs-at? 4 "par" "d2d")))
  (is (not (m/runs-at? 4 "zh" "run")))
  (is (m/known-in? "x\n  GUEST_SWITCHES=\"VS_ROW VS_PAR VS_F6\"\n" "VS_PAR"))
  (is (not (m/known-in? "GUEST_SWITCHES=\"VS_PARX\"\n" "VS_PAR")))
  (is (not (m/known-in? "VS_PAR\n" "VS_PAR"))))

(deftest board
  (let [res (str m/results-header
                 "b1234567890abcde\td\tbrc_plain\tm\t100000\tVS_F6=0\t1\tyes\th\t10\t5\t2.00\t7\t1.0\tyes\t0\n"
                 "b1234567890abcde\td\tbrc_plain\ts\t20000\tVS_F6=0\t1\tNO\th\t10\t5\t2.00\t7\t9.0\tno\t0\n"
                 "b1234567890abcde\td\tbrc_plain\tm\t100000\tVS_F6=0,VS_PAR=0\t1\tfail\th\t0\t0\t-\t-\t9.0\tno\t134\n")
        b (m/render manifest res)
        ls (str/split b #"\n" -1)]
    (is (= "# Vanilla shape museum: scoreboard" (first ls)))
    (is (some (fn [l] (= l "Builders, in the order first measured: `b1234567890abcde`")) ls))
    (is (some (fn [l] (= l "## c01-group-fold")) ls))
    (is (some (fn [l] (= l "| probe | n | `b1234567` |")) ls))
    (is (some (fn [l] (= l "| brc_plain | 100000 | ✓ 2.00 a/u, 7 ns/u |")) ls))
    (is (some (fn [l] (= l "| lines_to_sink | 100000 | — |")) ls))
    (is (some (fn [l] (= l "| `b1234567` | brc_plain | m | VS_F6=0,VS_PAR=0 | 1 | ✗ rc 134 - a/u, ~- ns/u |")) ls))
    (is (some (fn [l] (= l "1 small-size runs, 0 with hash ✓. Not ✓: brc_plain@b1234567 (NO)")) ls))
    (is (= "" (last ls)))
    (is (not (str/ends-with? b "\n\n")))))
