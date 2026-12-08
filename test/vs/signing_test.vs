;; vs-test-tier: native
;; vs-test-timeout: 300
;; vs.signing — manifest signatures over vs.crypto Ed25519, pinned against the bytes the JavaScript-era vs.signing
;; (WebCrypto, atom.broker 19371a631) wrote: atom.broker's src/clojurians/mirror/manifest.json as committed at f97f15ce212,
;; signed under its dev seed (32 bytes of 0xAB). RFC 8032 is deterministic, so the same seed over the same canonical bytes
;; must give the committed signature byte for byte.
(ns signing-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.signing :as s]
            [vs.net.bytes :as b]))

(def BODY {"atom" "chat-log-tree" "authors" [{"name" "clojurians-mirror9 dev key" "pubkey" "ed25519:dev"}] "broker" "https://dev.atom.broker" "domain" "clojurians-mirror" "entry" "clojurians.mirror.app/boot!" "importmap" {"imports" {"clojurians.mirror.app" "/m/clojurians.mirror.app.js"}} "integrity" {"clojurians.mirror.app" "sha384-devkey-app-cid"} "meta" {"isDevKey" true "portStatus" "PORT_STATUS.md" "warning" "regenerate before deploy — production signing is via `vs sig`"} "modules" [{"bytes" 0 "deps" [] "hash" "sha384-devkey-app-cid" "id" "clojurians.mirror.app" "integrity" "sha384-devkey-app-cid" "url" "/m/clojurians.mirror.app.js"}] "name" "clojurians-mirror9" "runtime" {"vs-runtime" "0.1.0"} "schemaVersion" 1 "spec_hash" "sha384-devkey-spec-hash-placeholder" "targets" {"worker" {"assets" "../../../public/clojurians-mirror" "entry" "clojurians.mirror.app/boot!" "wrangler" "wrangler.toml"}} "version" "0.1.0"})

(def CANONICAL "{\"atom\":\"chat-log-tree\",\"authors\":[{\"name\":\"clojurians-mirror9 dev key\",\"pubkey\":\"ed25519:dev\"}],\"broker\":\"https://dev.atom.broker\",\"domain\":\"clojurians-mirror\",\"entry\":\"clojurians.mirror.app/boot!\",\"importmap\":{\"imports\":{\"clojurians.mirror.app\":\"/m/clojurians.mirror.app.js\"}},\"integrity\":{\"clojurians.mirror.app\":\"sha384-devkey-app-cid\"},\"meta\":{\"isDevKey\":true,\"portStatus\":\"PORT_STATUS.md\",\"warning\":\"regenerate before deploy — production signing is via `vs sig`\"},\"modules\":[{\"bytes\":0,\"deps\":[],\"hash\":\"sha384-devkey-app-cid\",\"id\":\"clojurians.mirror.app\",\"integrity\":\"sha384-devkey-app-cid\",\"url\":\"/m/clojurians.mirror.app.js\"}],\"name\":\"clojurians-mirror9\",\"runtime\":{\"vs-runtime\":\"0.1.0\"},\"schemaVersion\":1,\"spec_hash\":\"sha384-devkey-spec-hash-placeholder\",\"targets\":{\"worker\":{\"assets\":\"../../../public/clojurians-mirror\",\"entry\":\"clojurians.mirror.app/boot!\",\"wrangler\":\"wrangler.toml\"}},\"version\":\"0.1.0\"}")
(def DEV-SEED (vec (repeat 32 171)))
(def PUBKEY "248acbdbaf9e050196de704bea2d68770e519150d103b587dae2d9cad53dd930")
(def SIG "393d9392c351bb93b097a9f53a499a4e8c2e6c8d9f344e7c07a1eaaa0f70d3176ca76ccca42d1133a9f960545d821627cf58f608cc127370bd36f24a4c693f08")

(deftest canonical-json
  (testing "the committed body's canonical JSON is the JavaScript scheme's (sorted keys, no whitespace)"
    (is (= CANONICAL (s/canonical-json (s/canonicalize-manifest BODY)))))
  (testing "escapes as JSON.stringify writes them; keywords as keys; non-ASCII as it is"
    (is (= "{\"a\":[1,true,null],\"b\":\"q\\\"\\\\\\n\",\"c\":\"\u00e9\"}"
           (s/canonical-json {:c "\u00e9" "b" "q\"\\\n" :a [1 true nil]}))))
  (testing "outside the domain: refused"
    (is (thrown? Exception (s/canonical-json {"x" 1.5})))
    (is (thrown? Exception (s/canonical-json {1 2})))))

(deftest manifest-normal-form
  (is (= [{"id" "a" "deps" ["x" "y"]} {"id" "b"}]
         (get (s/canonicalize-manifest {"modules" [{"id" "b"} {"id" "a" "deps" ["y" "x"]}]}) "modules"))))

(deftest sign-the-committed-manifest
  (let [signed (s/sign-manifest BODY DEV-SEED {:signed-at "2026-04-25T00:00:00.000Z" :signer "dev"})]
    (is (= {"pubkey" PUBKEY "sig" SIG "signedAt" "2026-04-25T00:00:00.000Z" "signer" "dev"} (get signed "signature")))
    (is (= {:ok true :pubkey PUBKEY} (s/verify-manifest signed)))
    (is (= {:ok true :pubkey PUBKEY} (s/verify-manifest signed {:expected-pubkey PUBKEY})))))

(deftest verify-refusals
  (let [signed (assoc BODY "signature" {"pubkey" PUBKEY "sig" SIG "signedAt" "2026-04-25T00:00:00.000Z"})]
    (is (= {:ok true :pubkey PUBKEY} (s/verify-manifest signed)) "the committed signature, as WebCrypto wrote it")
    (is (= "signature-invalid" (:reason (s/verify-manifest (assoc signed "version" "0.1.1")))) "a changed body")
    (is (= "pubkey-mismatch" (:reason (s/verify-manifest signed {:expected-pubkey (apply str (repeat 64 "0"))}))))
    (is (= "signature-malformed" (:reason (s/verify-manifest (assoc-in signed ["signature" "sig"] "00")))))
    (is (= "not-signed" (:reason (s/verify-manifest BODY))))
    (is (= "manifest-not-object" (:reason (s/verify-manifest [1 2]))))))

(deftest seed-and-time-required
  (is (thrown? Exception (s/sign-manifest BODY [1 2 3] {:signed-at "t"})))
  (is (thrown? Exception (s/sign-manifest BODY DEV-SEED {}))))
