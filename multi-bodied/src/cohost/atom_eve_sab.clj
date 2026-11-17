(ns cohost.atom-eve-sab
  "Multi-bodied cohost, Route 1 (RULING-V.md): the JVM body's Eve
   hosting over domains whose regions are windows in the host's
   shared linear memory — cohost.atom-eve-file re-seated on the
   javabox-sab region adapter (eve/adapters/region/javabox-sab).

   The layout is the file hosting's, with names for paths: under
   the root name given to install! (\"mb\" in the probes),
     mb/registry   the startup domain (the registry atom)
     mb/prog-0001  program shard 1 (255 atom slots), and so on
   Each name is a persistent-atom-domain base path whose regions
   (.root/.rmap/.slabN) are directory windows, not files; the
   domain snapshot the host keeps is the artifact that plays the
   files' part across host runs.

   install! runs the body's half of the host protocol before any
   domain opens: sab-control-init! allocates the control block and
   the window directory in the shared memory and prints the
   control offset for the host; sab-await-manifest! waits until
   the host has published which windows the snapshot holds. A
   snapshot-backed <path>.root means the domain EXISTS: Eve's
   mint/join is decided by an exclusive create of that path in
   this body's filesystem (inside the artifact, an in-memory
   filesystem that starts empty every boot), so install! — and
   every domain open in this file, in case another body created
   the domain after install! — pre-places the empty token file
   for any root whose window already exists in the directory.
   With the token placed, Eve joins; without one, Eve creates.
   That is the whole create/join reconciliation, and it is why
   the choreography names one creator per domain: the creating
   body runs first, and joiners start only once its windows are
   live (the host starts this body's peers on its READY line).

   Atom naming is the file hosting's: each body's own mint
   ordinal names the atom, so bodies running the same program in
   the same order bind the same shared atoms.

   close-hosting! releases every domain it opened; durability is
   the region's force handshake, already spent by then — a disk
   domain's commits force as they publish, and the close forces
   the domain whole, so the host's snapshot at close is the
   body's last word."
  (:require [cohost.atom :as atom-layer]
            [eve.atom :as eve-atom]
            [eve.mem :as mem]
            [eve.deftype-proto.data :as eve-data]
            [eve.region :as region])
  (:import [java.io File]))

(defonce ^:private hosting
  (atom {:dir nil            ;; the root name (string)
         :registry nil       ;; the registry Eve atom
         :registry-domain nil
         :minted 0 :shards []}))       ;; [{:index n :path p :domain d :minted n}]

(def ^:private slots-per-domain 255)

(defn- place-token!
  "Pre-place the exclusive-create token for base-path when its
   root window already exists in the directory (snapshot-backed
   or live): Eve then joins the domain instead of initialising
   it over the loaded bytes."
  [base-path]
  (let [root-name (str base-path ".root")]
    (when (some? (region/sab-window-state root-name))
      (let [f (File. root-name)]
        (when-not (.exists f)
          (when-let [parent (.getParentFile f)]
            (.mkdirs parent))
          (spit f ""))))))

(defn- open-domain!
  "persistent-atom-domain, with create-or-join decided ONCE across
   every body on the shared memory.

   Eve picks the creator by an exclusive file create in the body's
   own file system, and each JVM here has its own: left to that,
   two bodies opening one new domain at the same moment would both
   initialise it. So the decision is taken in the shared memory
   first: a claim word in a window named <base>.claim, 0 unclaimed,
   1 being created, 2 ready. The body whose CAS takes 0 -> 1 is the
   creator; it opens the domain and publishes 2. Every other body
   waits for 2 and then joins (its token placed, so Eve joins and
   never re-initialises). A domain loaded from a snapshot arrives
   with its claim at 2, or — an older snapshot — with its root
   window present, which place-token! already turns into a join."
  [base-path]
  (let [claim (region/open-mmap-region (str base-path ".claim") 8)
        witness (long (mem/-cas-i32! claim 0 0 1))]
    (if (zero? witness)
      (do (place-token! base-path)
          ;; EVJ1 is Eve's own journal (ruling 2026-11-11 08:10 ET).
          ;; Leave the durable default on. Do not pass :journal? false.
          (let [d (eve-atom/persistent-atom-domain base-path)]
            (mem/-store-i32! claim 0 2)
            (mem/-notify-i32! claim 0 1024)
            d))
      (do (loop [waited 0]
            (let [v (long (mem/-load-i32 claim 0))]
              (when (not= v 2)
                (when (> waited 120)
                  (throw (ex-info "cohost.atom-eve-sab: the body creating this domain never finished"
                                  {:domain base-path :claim v})))
                (mem/-wait-i32! claim 0 v 1000)
                (recur (inc waited)))))
          (place-token! base-path)
          (eve-atom/persistent-atom-domain base-path)))))

(defn- shard-path [dir index]
  (str dir "/prog-" (format "%04d" index)))

(defn- open-shard! [dir index]
  (let [path (shard-path dir index)
        d (open-domain! path)]
    {:index index :path path :domain d :minted 0}))

(defn- shard! [index]
  ;; the already-open shard, or open it now; joining is Eve's call —
  ;; the shard may already exist, minted by another body.
  (or (some (fn [s] (when (= index (:index s)) s)) (:shards @hosting))
      (let [s (open-shard! (:dir @hosting) index)]
        (swap! hosting update :shards conj s)
        s)))

(defn- make-eve-atom [slab-init]
  (locking hosting
    ;; The name is this BODY's mint ordinal, never a shared count: the
    ;; nth atom a body mints is cohost.atom/<shard>-<slot> on every
    ;; body, so bodies running the same program in the same order bind
    ;; the same shared atoms, and lookup-or-create resolves who
    ;; creates. (A shared counter gave each body its own name for the
    ;; same mint — measured 2026-11-09, STATUS bank 13.)
    (let [n (:minted @hosting)
          index (inc (quot n slots-per-domain))
          s (shard! index)]
      (swap! hosting (fn [h]
                       (-> h
                           (update :minted inc)
                           (update :shards
                                   (fn [ss] (mapv (fn [x] (if (= index (:index x)) (update x :minted inc) x)) ss))))))
      (eve-atom/lookup-or-create-mmap-atom!
       (:domain s)
       (str "cohost.atom/" index "-" (rem n slots-per-domain))
       slab-init))))

(defn- registry-eve-atom []
  (locking hosting
    (or (:registry @hosting)
        (let [dir (:dir @hosting)
              dom (open-domain! (str dir "/registry"))
              ra (eve-atom/lookup-or-create-mmap-atom!
                  dom "cohost.registry/table" {})]
          (swap! hosting assoc :registry-domain dom :registry ra)
          ra))))

;; The tier handles are the file hosting's, verbatim in shape: a
;; :disk atom already lives in its own domain; :net is Eve's
;; network atom adapted to the IDeref/IAtom shape the layer calls.

(defn- disk-handle
  "A :disk-tier atom in this topology lives in program shard 1's
   domain, under a name that carries its declared path: one host,
   one shared memory, ONE domain. Eve's ClojureScript seat holds one
   mapped domain at a time per process (its slabs are module state:
   adapters/slab/module process_slab.cljs) — a second domain opened
   for the mailbox replaced the program domain's slabs under the
   participant and its program atom then read the mailbox's blocks
   (measured 2026-11-09, STATUS bank 15). Both seats of the SAB
   hosting place :disk atoms the same way so the names meet."
  [m init]
  (let [d (:domain (shard! 1))]
    (eve-atom/lookup-or-create-mmap-atom!
     d (str (:eve/name m) "@" (:eve/path m)) init)))

(defn- net-handle [m init]
  (let [na-remote (requiring-resolve 'eve.net.atom/remote-atom)
        na-deref (requiring-resolve 'eve.net.atom/deref)
        na-swap (requiring-resolve 'eve.net.atom/swap!)
        atom-id (requiring-resolve 'eve.net.gateway/atom-id)
        cfg (cond-> {:endpoint (:eve/endpoint m)
                     :domain-id (:eve/domain-id m)
                     :atom-id (atom-id (:eve/name m))
                     :api-key (:eve/api-key m)}
              (:eve/gak m) (assoc :gak (:eve/gak m)))
        ra (if-let [p (:eve/platform m)] (na-remote cfg p) (na-remote cfg))
        sw (fn [f] (na-swap ra f))]
    (let [cur (na-deref ra)]
      (when (and (nil? cur) (some? init))
        (sw (fn [c] (if (nil? c) init c)))))
    (reify
      clojure.lang.IDeref
      (deref [_] (na-deref ra))
      clojure.lang.IAtom
      (swap [_ f] (sw f))
      (swap [_ f x] (sw #(f % x)))
      (swap [_ f x y] (sw #(f % x y)))
      (swap [_ f x y more] (sw #(apply f % x y more)))
      (reset [_ v] (sw (constantly v)))
      (compareAndSet [_ o n]
        (let [hit (volatile! false)]
          (sw (fn [c] (if (= c o) (do (vreset! hit true) n) (do (vreset! hit false) c))))
          @hit)))))

(defn- make-tier-atom [kind m init]
  (case kind
    :disk (disk-handle m init)
    :net (net-handle m init)))

(defn install!
  "Run the body's half of the host protocol, then register this
   seat's SAB-domain Eve factory with the portable layer. Takes
   the root name: (install! {:dir \"mb\"}). Returns true."
  [{:keys [dir]}]
  (assert (string? dir) "cohost.atom-eve-sab/install! needs {:dir <string>}")
  (region/sab-control-init!)
  (region/sab-await-manifest!)
  ;; token pre-placement for every snapshot-backed domain, this
  ;; hosting's own or any body's (a :disk tier path included).
  (doseq [name (region/sab-snapshot-names)]
    (when (.endsWith ^String name ".root")
      (place-token! (subs name 0 (- (count name) 5)))))
  (swap! hosting assoc :dir dir)
  (atom-layer/install-factory! {:make-atom make-eve-atom
                                :make-tier-atom make-tier-atom
                                :frame-atom (fn [h] (eve-atom/meta-atom h {}))
                                :registry-atom registry-eve-atom
                                :eve-value? (fn [v]
                                              (satisfies? eve-data/IEveRoot v))})
  true)

(defn close-hosting!
  "Release every domain this hosting opened in this process (the
   registry domain and all program shards). The snapshot stays
   with the host; this process's atoms are invalid afterwards."
  []
  (locking hosting
    (let [s @hosting]
      (doseq [sh (:shards s)]
        (eve-atom/close-atom-domain! (:domain sh)))
      (when-let [d (:registry-domain s)]
        (eve-atom/close-atom-domain! d))
      (reset! hosting {:dir (:dir s) :registry nil :registry-domain nil :minted 0 :shards []})
      true)))

(defn root-digests
  "The two digests of a layer atom's current Eve root, as in
   cohost.atom-eve: :seal (Eve's stored version) and :sha256
   (SHA-256 over the root's canonical codec bytes, 8 i32 words)."
  [a]
  (let [h (atom-layer/eve-handle a)
        compute (requiring-resolve 'eve.digest/compute-digest)]
    {:seal (eve-atom/seal h)
     :sha256 (@compute @h)}))

(defn hosting-state
  "Domain counts for probes and the report."
  []
  (let [s @hosting]
    {:dir (:dir s)
     :registry? (some? (:registry s))
     :shards (mapv (fn [sh] {:index (:index sh)
                             :path (:path sh)
                             :atoms (:minted sh)})
                   (:shards s))}))
