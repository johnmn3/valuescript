@@@ fr-materialise-text
;; the range's bytes as a string, inside the bracket: pread of [off, off+len) only (FRRANGE), a short read a
;; stamp-class change (fr-pread! throws with :pos/:got), re-stamped
(defn fr-materialise-text [range]
  (let [fd (fr-open-stamped range)
        off (rt-struct-get range 2)
        out (fr-read-text range fd off (+ off (rt-struct-get range 3)))]
    (fr-restamp-close! range fd)
    out))
@@@ fr-materialise-lines
;; the range's lines (FRRANGE: block-streamed, never the whole file; "" — an empty range — is [""])
(defn fr-materialise-lines [range]
  (fr-range-lines range))
@@@ fr-tail-end
(defn fr-tail-end [range]
  (let [size (file-range-size range)]
    (if (= size 0)
      0
      (let [fd (fr-open-stamped range)
            n (prog--min--2 size 65536)
            start (- size n)
            w (fr-win)
            got (fr-pread! range fd w start n)
            t (mmap/bytes w got)
            e (+ start (line-range-lim t (rt-strlen t)))]
        (fr-restamp-close! range fd)
        e))))
@@@ file-slices
(defn file-slices [range k]
  (let [size (file-range-size range)]
    (if (= size 0)
      (prog--vector--1 (prog--vector--3 range 0 0))
      (let [e (fr-tail-end range)
            fd (fr-open-stamped range)
            w (prog--max--2 1 k)
            win (fr-win)
            step (prog--quot--2 (+ size (dec w)) w)
            starts (loop [i 1 acc (rt-vec0) prev 0]
                     (if (< i w)
                       (let [nom (* i step)
                             al (if (< nom e) (fr-align range fd win nom e) e)
                             al (prog--max--2 al prev)]
                         (recur (+ i 1) (rt-vconj acc al) al))
                       acc))
            _ (fr-restamp-close! range fd)
            bounds (rt-vconj starts e)
            out (loop [i 0 acc (rt-vec0) prev 0]
                  (if (< i (rt-vcount bounds))
                    (let [nx (prog--nth--2 bounds i)]
                      (recur (+ i 1) (if (< prev nx) (rt-vconj acc (prog--vector--3 range prev (- nx prev))) acc) nx))
                    acc))]
        (if (= (rt-vcount out) 0) (prog--vector--1 (prog--vector--3 range 0 e)) out)))))
@@@ prog-h-file-slice-fold
(defn prog-h-file-slice-fold [desc reducef seed]
  (let [range (prog--nth--2 desc 0)
        off (prog--nth--2 desc 1)
        len (prog--nth--2 desc 2)]
    (if (= len 0)
      (if (= (file-range-size range) 0)
        (prog-h-fold-reduce reducef seed (prog--vector--1 ""))
        seed)
      (fr-walk (file-range (rt-struct-get range 0) (rt-struct-get range 1) off len)
               (fn [acc lines] (prog-h-fold-reduce reducef acc lines))
               seed))))
