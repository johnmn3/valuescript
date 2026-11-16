;; bytewin_d_test_semi_fix.vs — D2SEMI rewrite fragment (TEST-WRONG verdict)
;;
;; The bw2-inline-scan-corpus deftest in vs/test/vs/bytewin_d_test.vs, whole,
;; with ONE line changed: the semi row's expected side. The row as carried
;; grades bw2-find-semi — which scans (str/replace s "\n" ";") — against
;; (str/index-of s ";") computed on the ORIGINAL s. No corpus string
;; contains ";", so the carried expectation is (count s) for every string,
;; while a correct scan answers the first newline's index whenever s has
;; one. 12 of the 17 corpus strings contain "\n" — exactly the 12 rows that
;; fail identically on the Landing A and Landing D pairs (the defect is in
;; the test, so no pair, fused or not, can pass them).
;;
;; The fix searches the same string the scan reads. (count s) is untouched:
;; str/replace here is length-preserving, so it is the correct not-found
;; answer for both spellings. The nl row is untouched. Teeth kept: the row
;; still fails if the scan answers anything but the first-';' index of the
;; replaced string (a scan returning the bound, or a wrong index, still
;; trips it on the 12 newline strings).

(deftest bw2-inline-scan-corpus
  (doseq [s bw2-corpus]
    (is (= (or (str/index-of s "\n") (count s)) (bw2-find-nl s)) (str "nl " (pr-str s)))
    (is (= (or (str/index-of (str/replace s "\n" ";") ";") (count s)) (bw2-find-semi (str/replace s "\n" ";"))) (str "semi " (pr-str s)))))
