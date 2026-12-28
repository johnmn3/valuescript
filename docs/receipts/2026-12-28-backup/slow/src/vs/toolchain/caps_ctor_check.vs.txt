(ns vs.toolchain.caps-ctor-check
  "Phase 1 minting gate (wasi-capability-mapping IMPL-PLAN section 2):
   grep source under src/ for carrier constructor references outside
   vs.host.*. The full Phase 0 census is a later phase; this is only
   the constructor grep named as a gate in section 2.

   A constructor reference is the arrow factory, the positional
   constructor form, or the emitted vs-new factory name. Bare field
   tokens such as CDP Network.enable are not constructors and are not
   flagged. Markdown is not searched."
  (:require [clojure.string :as str]
            [vs.file :as file]))

(def carrier-types
  "deftype names minted in vs.host.wasi and vs.host.frame."
  ["StreamIn" "StreamOut" "Pollable" "WallClock" "MonoClock"
   "SecureRandom" "InsecureRandom" "Seed" "TcpSocket" "UdpSocket"
   "Network" "Environment" "Exit" "Terminal" "HttpReq" "HttpResp"
   "HttpFieldsMap" "HttpClient" "DirDescriptor" "Preopens"
   "FrameStreamIn" "FrameStreamOut" "FrameTcp" "FrameUdp" "Net"
   "TimerClock" "FrameRandom" "KvStore" "FsDir"])

(defn host-path?
  "true when p is vs.host or a vs.host.* file (src/vs/host.vs or src/vs/host/...)."
  [p]
  (or (str/ends-with? p "/src/vs/host.vs")
      (= p "src/vs/host.vs")
      (str/includes? p "/src/vs/host/")
      (str/starts-with? p "src/vs/host/")))

(defn- slurp-src [p]
  (try (file/read-file p)
       (catch Exception e
         (try (file/read-file (str "vs/" p))
              (catch Exception e2
                (throw (ex-info (str "caps-ctor-check: cannot read " p)
                                {:path p})))))))

(defn- dot [] (str (char 46)))

(defn- patterns-for [t]
  [(str "->" t)
   (str "(" t (dot))
   (str t "--vs-new")])

(defn all-patterns
  []
  (vec (mapcat patterns-for carrier-types)))

(defn scan-text
  "Hits in text: a vector of {:pattern pat}."
  [text]
  (vec (keep (fn [pat]
               (when (and (string? text) (str/includes? text pat))
                 {:pattern pat}))
             (all-patterns))))

(defn scan-files
  "Scan the given .vs paths. Returns {:files n :hits [...]}.
   A hit is {:path p :pattern pat} for a file outside vs.host.*."
  [paths]
  (let [hits (vec (mapcat (fn [p]
                            (if (host-path? p)
                              []
                              (map (fn [h] (assoc h :path p))
                                   (scan-text (slurp-src p)))))
                          paths))]
    {:files (count paths) :hits hits}))

(defn read-path-list
  "Lines of a committed src/ path list (src/... vs files), skipping blanks."
  [list-path]
  (let [raw (slurp-src list-path)]
    (vec (filter (fn [l] (and (pos? (count l)) (str/starts-with? l "src/")))
                 (str/split-lines raw)))))
