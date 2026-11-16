(in-ns 'vs.analyzer)
(defn zz-has [i needle] (let [e (form-nth (deref zz-all) i) s (str (form-nth e 1))] (str i " has " needle "=" (not (nil? (clojure.string/index-of s needle))) " len=" (count s))))
(str (zz-has 3 "prog-h-line-parts") " | " (zz-has 3 "line-range-eol") " | " (zz-has 3 "rt-window-parts") " | " (zz-has 4 "prog-h-fold-slices") " | " (zz-has 5 "prog-h-fold-line-chunks"))
(let [s (str (form-nth (form-nth (deref zz-all) 3) 1)) i (clojure.string/index-of s "prog-h-line-parts")] (if (nil? i) "NO LINE ARM" (subs s (max 0 (- i 200)) (min (count s) (+ i 1500)))))
