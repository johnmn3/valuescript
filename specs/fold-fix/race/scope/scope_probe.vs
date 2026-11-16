(ns scope-probe)
(defn e0-scan [b0 start end w0]
  (let [w (long w0)
        b (long b0)
        endl (long end)
        tb (unchecked-add w 128)
        mask (long (mmap/i64 w))
        ecap (long (mmap/i64 (unchecked-add w 24)))
        ncap (long (mmap/i64 (unchecked-add w 32)))
        ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40))))
        names (unchecked-add w (long (mmap/i64 (unchecked-add w 48))))
        semi (bit-or (bit-shift-left 993737531 32) 993737531)
        nls (bit-or (bit-shift-left 168430090 32) 168430090)
        ones (bit-or (bit-shift-left 16843009 32) 16843009)
        high (bit-or (bit-shift-left 2155905152 32) 2155905152)
        kmul (bit-or (bit-shift-left 2654435769 32) 2135587861)]
    (loop [lstart (long start)
           p (long start)
           h 0
           rows 0
           idx -1
           temp 0
           namelen 0
           nl 0
           cpk -1
           ntop (long (mmap/i64 (unchecked-add w 8)))]
      (cond
        ;; the probe of slot idx; cpk is the key-compare offset here: 0 on entry to each slot, + 8 per matching word
        (>= idx 0)
        (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 0)
          (if (if (< (mmap/i64 (unchecked-add w 16)) ecap) (< (unchecked-add ntop namelen) ncap) false)
            (do
              (mmap/i32! (unchecked-add tb (bit-shift-left idx 5)) h)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) 1)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16) namelen)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20) ntop)
              (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) temp)
              (mmap/i32! (unchecked-add ents (bit-shift-left (mmap/i64 (unchecked-add w 16)) 2)) idx)
              (mmap/i64! (unchecked-add w 16) (unchecked-inc (mmap/i64 (unchecked-add w 16))))
              (recur lstart p h rows -1 temp namelen nl 0 ntop))
            -2)
          (if (= (bit-and (mmap/i32 (unchecked-add tb (bit-shift-left idx 5))) 0xFFFFFFFF) h)
            (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16)) namelen)
              (let [d (bit-xor (mmap/i64 (unchecked-add b (unchecked-add lstart cpk)))
                               (mmap/i64 (unchecked-add names (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20)) cpk))))
                    rk (unchecked-subtract namelen cpk)]
                (if (> rk 8)
                  (if (= d 0)
                    (recur lstart p h rows idx temp namelen nl (unchecked-add cpk 8) ntop)
                    (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))
                  (if (= (bit-shift-left (bit-shift-left d (bit-shift-left (unchecked-subtract 8 rk) 2)) (bit-shift-left (unchecked-subtract 8 rk) 2)) 0)
                    (do
                      (if (< temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4)))
                        (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp)
                        nil)
                      (if (> temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8)))
                        (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp)
                        nil)
                      (let [c1 (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 1)
                            sm (unchecked-add (mmap/i64 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24)) temp)]
                        (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) c1)
                        (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) sm)
                        (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 ntop)))
                    (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))))
              (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))
            (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)))
        ;; a new station's name copied into the names area, a byte a turn
        (>= cpk 0)
        (if (< cpk namelen)
          (do
            (mmap/u8! (unchecked-add names (unchecked-add ntop cpk)) (mmap/u8 (unchecked-add b (unchecked-add lstart cpk))))
            (recur lstart p h rows -1 temp namelen nl (unchecked-inc cpk) ntop))
          (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 (unchecked-add ntop namelen)))
        (>= lstart endl)
        (do (mmap/i64! (unchecked-add w 8) ntop) rows)
        :else
        (let [wd (mmap/i64 (unchecked-add b p))
              x (bit-xor wd semi)
              t (bit-and (bit-and (unchecked-subtract x ones) (bit-xor x -1)) high)
              y (bit-xor wd nls)
              u (bit-and (bit-and (unchecked-subtract y ones) (bit-xor y -1)) high)
              tu (bit-or t u)]
          (if (= tu 0)
            (recur lstart (unchecked-add p 8) (unchecked-multiply (bit-xor h wd) kmul) rows -1 0 0 0 -1 ntop)
            (let [lb (bit-and tu (unchecked-subtract 0 tu))]
              (if (= (bit-and t lb) 0)
                -1
                (let [pos (unchecked-subtract (unsigned-bit-shift-right (unchecked-multiply (bit-and (unchecked-subtract lb 1) ones) ones) 56) 1)
                      hw (unchecked-multiply (bit-xor h (bit-and wd (unchecked-subtract (bit-shift-left 1 (bit-shift-left pos 3)) 1))) kmul)
                      hk (bit-and (bit-xor hw (unsigned-bit-shift-right hw 29)) 0xFFFFFFFF)
                      ts (unchecked-add p (unchecked-add pos 1))
                      tw (mmap/i64 (unchecked-add b ts))
                      sgn (bit-shift-right (bit-shift-left (bit-xor tw -1) 59) 63)
                      sh (unsigned-bit-shift-right tw (bit-and sgn 8))
                      d1 (bit-and (unsigned-bit-shift-right (bit-xor sh -1) 12) 1)
                      n (bit-or (bit-shift-left sh (bit-shift-left d1 3)) (unchecked-multiply d1 48))
                      v (bit-xor n 43758006320)
                      bad (bit-or (bit-and v 1099259965680)
                                  (bit-or (bit-and (unchecked-add v 100664838) 268439568)
                                          (bit-and sgn (bit-xor (bit-and tw 255) 45))))]
                  (if (= bad 0)
                    (recur lstart p hk rows (bit-and hk mask)
                           (unchecked-subtract (bit-xor (unchecked-add (unchecked-add (unchecked-multiply (bit-and v 15) 100)
                                                                                      (unchecked-multiply (bit-and (unsigned-bit-shift-right v 8) 15) 10))
                                                                       (bit-and (unsigned-bit-shift-right v 24) 15))
                                                        sgn)
                                               sgn)
                           (unchecked-subtract (unchecked-add p pos) lstart)
                           (unchecked-add ts (unchecked-subtract (unchecked-add (bit-and sgn 1) 4) d1))
                           0 ntop)
                    -1))))))))))

(defn e1-scan [b0 start end w0]
  (let [w (long w0)
        b (long b0)
        endl (long end)
        tb (unchecked-add w 128)
        mask (long (mmap/i64 w))
        ecap (long (mmap/i64 (unchecked-add w 24)))
        ncap (long (mmap/i64 (unchecked-add w 32)))
        ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40))))
        names (unchecked-add w (long (mmap/i64 (unchecked-add w 48))))
        semi (bit-or (bit-shift-left 993737531 32) 993737531)
        nls (bit-or (bit-shift-left 168430090 32) 168430090)
        ones (bit-or (bit-shift-left 16843009 32) 16843009)
        high (bit-or (bit-shift-left 2155905152 32) 2155905152)
        kmul (bit-or (bit-shift-left 2654435769 32) 2135587861)]
    (loop [lstart (long start)
           p (long start)
           h 0
           rows 0
           idx -1
           temp 0
           namelen 0
           nl 0
           cpk -1
           ntop (long (mmap/i64 (unchecked-add w 8)))]
      (cond
        ;; the probe of slot idx; cpk is the key-compare offset here: 0 on entry to each slot, + 8 per matching word
        (>= idx 0)
        (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 0)
          (if (< (mmap/i64 (unchecked-add w 16)) ecap)
           (if (< (unchecked-add ntop namelen) ncap)
            (do
              (mmap/i32! (unchecked-add tb (bit-shift-left idx 5)) h)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) 1)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16) namelen)
              (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20) ntop)
              (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) temp)
              (mmap/i32! (unchecked-add ents (bit-shift-left (mmap/i64 (unchecked-add w 16)) 2)) idx)
              (mmap/i64! (unchecked-add w 16) (unchecked-inc (mmap/i64 (unchecked-add w 16))))
              (recur lstart p h rows -1 temp namelen nl 0 ntop))
            -2)
           -2)
          (if (= (bit-and (mmap/i32 (unchecked-add tb (bit-shift-left idx 5))) 0xFFFFFFFF) h)
            (if (= (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 16)) namelen)
              (let [d (bit-xor (mmap/i64 (unchecked-add b (unchecked-add lstart cpk)))
                               (mmap/i64 (unchecked-add names (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 20)) cpk))))
                    rk (unchecked-subtract namelen cpk)]
                (if (> rk 8)
                  (if (= d 0)
                    (recur lstart p h rows idx temp namelen nl (unchecked-add cpk 8) ntop)
                    (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))
                  (if (= (bit-shift-left (bit-shift-left d (bit-shift-left (unchecked-subtract 8 rk) 2)) (bit-shift-left (unchecked-subtract 8 rk) 2)) 0)
                    (do
                      (if (< temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4)))
                        (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 4) temp)
                        nil)
                      (if (> temp (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8)))
                        (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 8) temp)
                        nil)
                      (let [c1 (unchecked-add (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12)) 1)
                            sm (unchecked-add (mmap/i64 (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24)) temp)]
                        (mmap/i32! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 12) c1)
                        (mmap/i64! (unchecked-add (unchecked-add tb (bit-shift-left idx 5)) 24) sm)
                        (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 ntop)))
                    (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))))
              (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop))
            (recur lstart p h rows (bit-and (unchecked-inc idx) mask) temp namelen nl 0 ntop)))
        ;; a new station's name copied into the names area, a byte a turn
        (>= cpk 0)
        (if (< cpk namelen)
          (do
            (mmap/u8! (unchecked-add names (unchecked-add ntop cpk)) (mmap/u8 (unchecked-add b (unchecked-add lstart cpk))))
            (recur lstart p h rows -1 temp namelen nl (unchecked-inc cpk) ntop))
          (recur (unchecked-inc nl) (unchecked-inc nl) 0 (unchecked-inc rows) -1 0 0 0 -1 (unchecked-add ntop namelen)))
        (>= lstart endl)
        (do (mmap/i64! (unchecked-add w 8) ntop) rows)
        :else
        (let [wd (mmap/i64 (unchecked-add b p))
              x (bit-xor wd semi)
              t (bit-and (bit-and (unchecked-subtract x ones) (bit-xor x -1)) high)
              y (bit-xor wd nls)
              u (bit-and (bit-and (unchecked-subtract y ones) (bit-xor y -1)) high)
              tu (bit-or t u)]
          (if (= tu 0)
            (recur lstart (unchecked-add p 8) (unchecked-multiply (bit-xor h wd) kmul) rows -1 0 0 0 -1 ntop)
            (let [lb (bit-and tu (unchecked-subtract 0 tu))]
              (if (= (bit-and t lb) 0)
                -1
                (let [pos (unchecked-subtract (unsigned-bit-shift-right (unchecked-multiply (bit-and (unchecked-subtract lb 1) ones) ones) 56) 1)
                      hw (unchecked-multiply (bit-xor h (bit-and wd (unchecked-subtract (bit-shift-left 1 (bit-shift-left pos 3)) 1))) kmul)
                      hk (bit-and (bit-xor hw (unsigned-bit-shift-right hw 29)) 0xFFFFFFFF)
                      ts (unchecked-add p (unchecked-add pos 1))
                      tw (mmap/i64 (unchecked-add b ts))
                      sgn (bit-shift-right (bit-shift-left (bit-xor tw -1) 59) 63)
                      sh (unsigned-bit-shift-right tw (bit-and sgn 8))
                      d1 (bit-and (unsigned-bit-shift-right (bit-xor sh -1) 12) 1)
                      n (bit-or (bit-shift-left sh (bit-shift-left d1 3)) (unchecked-multiply d1 48))
                      v (bit-xor n 43758006320)
                      bad (bit-or (bit-and v 1099259965680)
                                  (bit-or (bit-and (unchecked-add v 100664838) 268439568)
                                          (bit-and sgn (bit-xor (bit-and tw 255) 45))))]
                  (if (= bad 0)
                    (recur lstart p hk rows (bit-and hk mask)
                           (unchecked-subtract (bit-xor (unchecked-add (unchecked-add (unchecked-multiply (bit-and v 15) 100)
                                                                                      (unchecked-multiply (bit-and (unsigned-bit-shift-right v 8) 15) 10))
                                                                       (bit-and (unsigned-bit-shift-right v 24) 15))
                                                        sgn)
                                               sgn)
                           (unchecked-subtract (unchecked-add p pos) lstart)
                           (unchecked-add ts (unchecked-subtract (unchecked-add (bit-and sgn 1) 4) d1))
                           0 ntop)
                    -1))))))))))

(println "ok" (e0-scan 0 8 8 0) )
