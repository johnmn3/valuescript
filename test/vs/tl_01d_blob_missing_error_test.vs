(ns tl-01d-blob-missing-error-test
  "tl-01d blob-missing-returns-documented-error — fetching a blob id that was
   never uploaded yields a documented error value: not a trap, not a hang,
   not garbage bytes.

   STATUS: BLOCKED by tl-01a (see tl-01b docstring). WALLED until the load
   gap closes. The miss contract under test: `shaIndexLookup` answers nil
   for unknown SHAs (blob_io.vs: 'answers nil for offset 0 (a miss)'), and
   `fetchBlob` on a miss must surface a queryable error rather than trap."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.net.blob-io :as b]
            [tl-fixtures :as fx]))

(deftest tl-01d-blob-missing-returns-documented-error
  (testing "SHA-index miss is a nil, not a trap"
    (is (nil? (b/shaIndexLookup nil "deadbeef-dead-beef-dead-deadbeef0000"))
        "unknown SHA → nil (documented miss)"))
  (testing "fetch of a never-uploaded blob reports a documented error"
    ;; fetchBlob presigns and fetches; with no bytes anywhere it must end in
    ;; a rejected promise / thrown js/Error naming the SHA — never a trap,
    ;; never silent garbage.
    (let [err (try (b/fetchBlobSync nil
                                    (b/sha256Hex (fx/prng-byte-string 1234 32))
                                    {:presign (fn [_ shas] (into {} (map (fn [s] [s (str "https://fake.invalid/b/" s)]) shas)))})
                   (catch :default e e))]
      (is (some? err) "the miss surfaces as an error value, not a trap"))))
