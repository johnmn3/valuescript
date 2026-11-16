(in-ns 'vs.analyzer)
(defn zz-find-form [needle] (loop [i (- (form-count (deref zz-all)) 1)] (if (< i 0) "none" (let [s (str (form-nth (form-nth (deref zz-all) i) 1))] (if (nil? (clojure.string/index-of s needle)) (recur (- i 1)) (str i " unchanged=" (form-nth (form-nth (deref zz-all) i) 0) " caps=" (form-count (form-nth (form-nth (deref zz-all) i) 2)) " :: " (clojure.string/replace s "\n" "~")))))))
(zz-find-form "(def stats ")
