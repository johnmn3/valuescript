(ns library-store-test
  "The library store and the pack's shelf (vs.main.library-store): VS's own files have one name wherever VS is installed, and
   a file's records are taken from whichever store holds most of its forms."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is]]
            [vs.main.fs :as fs]
            [vs.main.library-store :as store]
            [vs.toolchain.session :as ses]))

(deftest vs-own-files-are-named-from-its-root
  (is (= "vs%src%java%util%Locale.vs" (store/logical-name "/opt/vs" "/opt/vs/src/java/util/Locale.vs") (store/logical-name "/home/u/v" "/home/u/v/src/java/util/Locale.vs")))
  (is (= "vs%vendor%cohost%src%cohost%ring.cljc" (store/logical-name "/opt/vs" "/opt/vs/vendor/cohost/src/cohost/ring.cljc")))
  (is (= "lib%home%u%lib%a.clj" (store/logical-name "/opt/vs" "/home/u/lib/a.clj")))
  (is (= "lib%opt%vs%test%a.vs" (store/logical-name "/opt/vs" "/opt/vs/test/a.vs")) "a file that is no part of the product")
  (is (= "lib%opt%vsx%src%a.vs" (store/logical-name "/opt/vs" "/opt/vsx/src/a.vs")))
  (is (= "libvs%carried-resources" (store/logical-name "/opt/vs" "vs/carried-resources")))
  (is (= [true true false false] (mapv store/own? ["vs%src%a.vs" "vs%vendor%b.vs" "lib%src%a.vs" "libvs%carried-resources"]))))

(def dir (str "build/library-store-" (System/currentTimeMillis)))
(def mark (str/join (repeat 4 "0123456789abcdef")))
(defn- version! "a version of the file x in the store s: its forms, each with a record that says where it is from" [s v forms]
  (let [d (str dir "/" s "/vs%src%x.vs/" (subs mark 0 16) "/" v)]
    (doseq [[i f] (map-indexed vector forms)]
      (fs/mkdirs (str d "/x/f" i))
      (fs/write-file (str d "/x/f" i "/record") (str s "\n")))
    (fs/write-file (str d "/meta") (str/join (concat (map (fn [f] (str "form " (ses/sha f) "\n")) forms)
                                                     (map-indexed (fn [i f] (str "def " (ses/sha f) " x/f" i "\n")) forms))))))

(deftest taken-from-the-store-that-holds-most
  (try
    (version! "own" "1" ["(def a 1)"])
    (version! "pack" "1" ["(def a 1)" "(def b 2)"])
    (let [rec (str dir "/rec") unit (fn [& fs] [{:logical "vs%src%x.vs" :mark mark :forms fs}]) from (fn [n] (str/trim (or (fs/read-text (str rec "/x/" n "/record")) "")))]
      (is (= ["vs%src%x.vs"] (:taken (store/take! [(str dir "/own") (str dir "/pack")] rec (unit "(def a 1)" "(def b 2)")))))
      (is (= ["pack" "pack"] [(from "f0") (from "f1")]))
      (is (= ["vs%src%x.vs"] (:taken (store/take! [(str dir "/own") (str dir "/pack")] rec (unit "(def a 1)")))))
      (is (= "own" (from "f0")) "the machine's own first where both hold as much")
      (is (= [] (:taken (store/take! [(str dir "/none") (str dir "/pack")] rec (unit "(def c 3)"))))))
    (finally (fs/rm-rf dir))))
