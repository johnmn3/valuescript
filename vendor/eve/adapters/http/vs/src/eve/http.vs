(ns eve.http
  "eve's http feature (adapters/README.md) on ValueScript, over the vs.host bridge's fetch (VS's src/vs/host.vs: a
   frame on the program's stdout, the answer on its stdin; served by vs-term --bridge, Node, Workers and the browser).
   `platform` answers what this host lends eve.net (eve/src/eve/net/run.cljc): {:request f :request-all g}, f taking
   {:method :url :headers :body :as :body-as} and answering {:status :headers :body} SYNCHRONOUSLY — vs.host/fetch
   blocks the calling thread until its answer arrives. The body conventions are eve.net.run's, and :b64 is vs.host's
   own: :body-as :b64 sends the bytes its base64 :body names; :as :b64 answers the response body as base64. BYTES CROSS
   AS BYTES (VS's vs.host THE WIRE, its U1 2026-12-09; eve's U2: eve.net's bytes are eve.bin binaries): :body-as
   :bytes sends :body — a host byte array or an eve.bin binary — as the bridge's raw tail, and :as :bytes answers the
   response body as an eve.bin binary viewing the B1 binary the bridge answered (no copy, and no base64 on the way:
   eve.net.blobs views it with as-bin). Otherwise bodies are UTF-8 text. Header names are answered lower case. A transport failure, or a host that serves
   no fetch, answers {:error message}. request-all keeps up to vs.host/FETCH-ALL-LIMIT requests in flight at once."
  (:require [clojure.string :as str]
            [eve.deftype-proto.serialize :as ser]
            [vs.host :as host]))

(defn- b1
  "a request body's bytes as the B1 binary the bridge sends raw: a B1 as itself; an eve.bin binary its run's bytes
   (eve.bin's run: [host-bytes off]); a host byte array (eve.encoding's, what eve.net.bytes/host-bytes answers here)
   copied once into a B1"
  [x]
  (let [as-b1 (fn [hb] (if (binary? hb) hb (binary hb)))]
    (cond (binary? x) x
          (ser/bin? x) (let [r (ser/bin-run x) hb (as-b1 (nth r 0)) off (nth r 1) n (ser/bin-length x)]
                         (if (and (zero? off) (= n (count hb))) hb (vs.core/rt-bin-sub hb off (+ off n))))
          :else (as-b1 x))))

(defn- init
  "vs.host/fetch's init of an eve.net request: a :bytes body goes as the bridge's raw tail (a B1 binary :body), a :bytes
   answer is asked as bytes"
  [{:keys [method headers body as body-as]}]
  (cond-> {:method (or method "GET") :headers (or headers {})}
    (some? body) (assoc :body (if (= :bytes body-as) (b1 body) body))
    (= :b64 body-as) (assoc :body-as :b64)
    (= :b64 as) (assoc :as :b64)
    (= :bytes as) (assoc :as :bytes)))

(defn- bytes-body
  "an :as :bytes answer's body as an eve.bin binary over the B1 the bridge answered (no copy); an empty one for none"
  [b]
  (let [b (if (binary? b) b (binary))] (ser/bin-view b 0 (count b))))

(defn- answer
  "eve.net's answer of vs.host's response to req"
  [req resp]
  (if (contains? resp :error)
    {:error (str (:error resp))}
    {:status (:status resp)
     :headers (into {} (map (fn [[k v]] [(str/lower-case (name k)) v]) (:headers resp)))
     :body (if (= :bytes (:as req)) (bytes-body (:body resp)) (:body resp))}))

(defn- failure [e] {:error (or (ex-message e) (str e))})

(defn request
  [req]
  (try (answer req (host/fetch (str (:url req)) (init req)))
       (catch :default e (failure e))))

(defn request-all
  "the requests' answers in their order, up to vs.host/FETCH-ALL-LIMIT in flight at once (vs.host/fetch-all)"
  [reqs]
  (let [reqs (vec reqs)]
    (try (mapv answer reqs (host/fetch-all (mapv (fn [r] [(str (:url r)) (init r)]) reqs)))
         (catch :default e (let [f (failure e)] (mapv (fn [_] f) reqs))))))

(defn platform [] {:request request :request-all request-all})
