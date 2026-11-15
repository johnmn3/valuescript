;; Test: simple parallel chunk processing
(def file "/tmp/1brc_test.txt")
(def buf (file-bytes file))
(def len (alength buf))
(println "file len:" len)

;; Test one future counting lines in a range
(def f1
  (let [fpath file s 0 e len]
    (thread-future
      (fn []
        (let [b (file-bytes fpath)
              blen (alength b)]
          (loop [i s cnt 0]
            (if (>= i e)
              cnt
              (recur (inc i) (if (= (aget b i) 10) (inc cnt) cnt)))))))))

(println "lines:" @f1)
(println "done")
