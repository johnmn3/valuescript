(defn __row-flat [w0] (let [w (long w0) n (long (mmap/i64 (unchecked-add w 16)))]
 (if (<= n 8) nil
  (let [tb (unchecked-add w 128) ents (unchecked-add w (long (mmap/i64 (unchecked-add w 40)))) names (unchecked-add w (long (mmap/i64 (unchecked-add w 48))))
        xa (bit-and (unchecked-add (unchecked-add w (long (mmap/i64 (unchecked-add w 56)))) 15) -16) xb (unchecked-add xa (bit-shift-left n 2))
        rec (bit-and (unchecked-add (unchecked-add xb (bit-shift-left n 2)) 15) -16) ra (unchecked-add rec (unchecked-multiply 24 n)) rb (unchecked-add ra (bit-shift-left n 2))
        st (unchecked-add rb (bit-shift-left n 2)) hs (unchecked-add st 12288)
        ix (do (loop [j 0] (if (< j n) (do (mmap/i32! (unchecked-add xa (bit-shift-left j 2)) (mmap/i32 (unchecked-add ents (bit-shift-left j 2)))) (recur (unchecked-inc j))) nil))
             (loop [width 1 src xa dst xb]
               (if (< width n)
                 (do (loop [lo 0]
                       (if (< lo n)
                         (let [mid (min (unchecked-add lo width) n) hi (min (unchecked-add lo (bit-shift-left width 1)) n)]
                           (loop [i lo j mid k lo]
                             (if (< k hi)
                               (if (if (< i mid)
                                     (if (< j hi)
                                       (let [sx (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) 5))
                                             sy (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) 5))
                                             lx (long (mmap/i32 (unchecked-add sx 16))) ly (long (mmap/i32 (unchecked-add sy 16)))]
                                         (if (= lx ly)
                                           (let [px (unchecked-add names (long (mmap/i32 (unchecked-add sx 20)))) py (unchecked-add names (long (mmap/i32 (unchecked-add sy 20))))]
                                             (loop [c 0] (if (< c lx) (let [u (long (mmap/u8 (unchecked-add px c))) v (long (mmap/u8 (unchecked-add py c)))] (if (= u v) (recur (unchecked-inc c)) (< u v))) true)))
                                           (if (< lx 256) (if (< ly 256) (< lx ly) true)
                                             (if (< ly 256) false
                                               (loop [s 0] (let [u (bit-and (bit-shift-right lx s) 255) v (bit-and (bit-shift-right ly s) 255)] (if (= u v) (recur (unchecked-add s 8)) (if (< u v) true false))))))))
                                       true)
                                     false)
                                 (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) (recur (unchecked-inc i) j (unchecked-inc k)))
                                 (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) (recur i (unchecked-inc j) (unchecked-inc k))))
                               nil))
                           (recur (unchecked-add lo (bit-shift-left width 1))))
                         nil))
                     (recur (bit-shift-left width 1) dst src))
                 (long src))))
        kbytes (loop [j 0 t 0] (if (< j n) (recur (unchecked-inc j) (unchecked-add t (long (mmap/i32 (unchecked-add (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ents (bit-shift-left j 2)))) 5)) 16))))) t))
        _h (loop [i 0]
             (if (< i n)
               (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left i 2)))) 5)) l (long (mmap/i32 (unchecked-add s 16))) src (unchecked-add names (long (mmap/i32 (unchecked-add s 20)))) r (unchecked-add rec (unchecked-multiply 24 i))]
                 (mmap/u8! hs 1)
                 (loop [k 0] (if (< k l) (do (mmap/u8! (unchecked-add (unchecked-add hs 1) k) (mmap/u8 (unchecked-add src k))) (recur (unchecked-inc k))) nil))
                 (vs.core/rt-xxh3-128! hs (unchecked-inc l) r)
                 (mmap/i32! (unchecked-add r 16) i)
                 (mmap/i32! (unchecked-add ra (bit-shift-left i 2)) i)
                 (recur (unchecked-inc i)))
               nil))
        ro (loop [width 1 src ra dst rb]
             (if (< width n)
               (do (loop [lo 0]
                     (if (< lo n)
                       (let [mid (min (unchecked-add lo width) n) hi (min (unchecked-add lo (bit-shift-left width 1)) n)]
                         (loop [i lo j mid k lo]
                           (if (< k hi)
                             (if (if (< i mid)
                                   (if (< j hi)
                                     (let [ri (long (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) rj (long (mmap/i32 (unchecked-add src (bit-shift-left j 2))))
                                           ha (unchecked-add rec (unchecked-multiply 24 ri)) hb (unchecked-add rec (unchecked-multiply 24 rj))]
                                       (loop [s 0]
                                         (if (<= s 125)
                                           (let [bi (bit-shift-right s 3) bo (bit-and s 7)
                                                 ca (if (>= bi 15) (long (mmap/u8 (unchecked-add ha 15))) (bit-or (long (mmap/u8 (unchecked-add ha bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add ha bi) 1))) 8)))
                                                 cb (if (>= bi 15) (long (mmap/u8 (unchecked-add hb 15))) (bit-or (long (mmap/u8 (unchecked-add hb bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add hb bi) 1))) 8)))
                                                 ma (bit-and (bit-shift-right ca bo) 31) mb (bit-and (bit-shift-right cb bo) 31)]
                                             (if (= ma mb) (recur (unchecked-add s 5)) (if (< ma mb) true false)))
                                           (if (<= ri rj) true false))))
                                     true)
                                   false)
                               (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left i 2)))) (recur (unchecked-inc i) j (unchecked-inc k)))
                               (do (mmap/i32! (unchecked-add dst (bit-shift-left k 2)) (mmap/i32 (unchecked-add src (bit-shift-left j 2)))) (recur i (unchecked-inc j) (unchecked-inc k))))
                             nil))
                         (recur (unchecked-add lo (bit-shift-left width 1))))
                       nil))
                   (recur (bit-shift-left width 1) dst src))
               (long src)))
        order (vs.core/rt-strleaf (bit-shift-left n 2))
        ob (long (vs.core/rt-blob-off order))
        _o (do (mmap/i32! st 0) (mmap/i32! (unchecked-add st 4) n) (mmap/i32! (unchecked-add st 8) 0)
             (loop [sp 1 out 0]
               (if (< 0 sp)
                 (let [e (unchecked-add st (unchecked-multiply 12 (unchecked-dec sp))) lo (long (mmap/i32 e)) hi (long (mmap/i32 (unchecked-add e 4))) s (long (mmap/i32 (unchecked-add e 8)))]
                   (if (< s 0)
                     (recur (unchecked-dec sp) (loop [a lo o out] (if (< a hi) (do (mmap/i32! (unchecked-add ob (bit-shift-left o 2)) (mmap/i32 (unchecked-add (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2)))))) 16))) (recur (unchecked-inc a) (unchecked-inc o))) o)))
                     (let [bi (bit-shift-right s 3) bo (bit-and s 7)
                           o2 (loop [a lo o out]
                                (if (< a hi)
                                  (let [b (loop [b (unchecked-inc a)]
                                            (if (< b hi)
                                              (let [ha (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2)))))) hb (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left b 2))))))
                                                    ca (if (>= bi 15) (long (mmap/u8 (unchecked-add ha 15))) (bit-or (long (mmap/u8 (unchecked-add ha bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add ha bi) 1))) 8)))
                                                    cb (if (>= bi 15) (long (mmap/u8 (unchecked-add hb 15))) (bit-or (long (mmap/u8 (unchecked-add hb bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add hb bi) 1))) 8)))]
                                                (if (= (bit-and (bit-shift-right ca bo) 31) (bit-and (bit-shift-right cb bo) 31)) (recur (unchecked-inc b)) b))
                                              b))]
                                    (if (= b (unchecked-inc a))
                                      (do (mmap/i32! (unchecked-add ob (bit-shift-left o 2)) (mmap/i32 (unchecked-add (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2)))))) 16))) (recur b (unchecked-inc o)))
                                      (recur b o)))
                                  o))
                           sp2 (loop [z hi sp2 (unchecked-dec sp)]
                                 (if (< lo z)
                                   (let [a (loop [a (unchecked-dec z)]
                                             (if (< lo a)
                                               (let [ha (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left (unchecked-dec a) 2)))))) hb (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left (unchecked-dec z) 2))))))
                                                     ca (if (>= bi 15) (long (mmap/u8 (unchecked-add ha 15))) (bit-or (long (mmap/u8 (unchecked-add ha bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add ha bi) 1))) 8)))
                                                     cb (if (>= bi 15) (long (mmap/u8 (unchecked-add hb 15))) (bit-or (long (mmap/u8 (unchecked-add hb bi))) (bit-shift-left (long (mmap/u8 (unchecked-add (unchecked-add hb bi) 1))) 8)))]
                                                 (if (= (bit-and (bit-shift-right ca bo) 31) (bit-and (bit-shift-right cb bo) 31)) (recur (unchecked-dec a)) a))
                                               a))]
                                     (if (< 1 (unchecked-subtract z a))
                                       (let [e (unchecked-add st (unchecked-multiply 12 sp2))
                                             h0 (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left a 2))))))
                                             h1 (unchecked-add rec (unchecked-multiply 24 (long (mmap/i32 (unchecked-add ro (bit-shift-left (unchecked-dec z) 2))))))
                                             same (if (= (mmap/i64 h0) (mmap/i64 h1)) (= (mmap/i64 (unchecked-add h0 8)) (mmap/i64 (unchecked-add h1 8))) false)]
                                         (mmap/i32! e a) (mmap/i32! (unchecked-add e 4) z) (mmap/i32! (unchecked-add e 8) (if same -1 (unchecked-add s 5)))
                                         (recur a (unchecked-inc sp2)))
                                       (recur a sp2)))
                                   sp2))]
                       (recur sp2 o2))))
                 out)))
        nv (if (< n 128) 1 (if (< n 16384) 2 3))
        kdata (bit-and (unchecked-add 32 (unchecked-add nv 5)) -4)
        kby (unchecked-add kdata (bit-shift-left (unchecked-inc n) 2))
        vstart (bit-and (unchecked-add (unchecked-add kby kbytes) 7) -8)
        vecn (unchecked-add vstart (unchecked-multiply 40 n))
        wide (> (unchecked-add (unchecked-add vecn (unchecked-add 1 nv)) (unchecked-add (bit-shift-left n 1) (unchecked-add nv 5))) 65528)
        ow (if wide 4 2)
        root (unchecked-add (unchecked-add vecn (unchecked-add 1 nv)) (unchecked-multiply ow n))
        len (bit-and (unchecked-add (unchecked-add root (unchecked-add (unchecked-add 1 nv) (bit-shift-left ow 1))) 7) -8)
        chunk (vs.core/rt-strleaf len)
        b (long (vs.core/rt-blob-off chunk))]
    (mmap/i32! b 827545157) (mmap/u8! (unchecked-add b 4) 1) (mmap/u8! (unchecked-add b 5) 0) (mmap/u16! (unchecked-add b 6) (if wide 1 0))
    (mmap/i32! (unchecked-add b 8) len) (mmap/i32! (unchecked-add b 12) root) (mmap/i32! (unchecked-add b 16) 0)
    (mmap/i32! (unchecked-add b 20) 0) (mmap/i32! (unchecked-add b 24) 0) (mmap/i32! (unchecked-add b 28) 0)
    (mmap/u8! (unchecked-add b 32) 35)
    (loop [p (unchecked-add b 33) v n] (if (< v 128) (do (mmap/u8! p v) (mmap/u8! (unchecked-inc p) 19) (loop [q (unchecked-add p 2)] (if (< q (unchecked-add b kdata)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil))) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))
    (loop [j 0 at 0]
      (if (< j n)
        (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left j 2)))) 5)) l (long (mmap/i32 (unchecked-add s 16))) src (unchecked-add names (long (mmap/i32 (unchecked-add s 20)))) dst (unchecked-add (unchecked-add b kby) at)]
          (mmap/i32! (unchecked-add (unchecked-add b kdata) (bit-shift-left j 2)) at)
          (loop [k 0] (if (< k l) (do (mmap/u8! (unchecked-add dst k) (mmap/u8 (unchecked-add src k))) (recur (unchecked-inc k))) nil))
          (recur (unchecked-inc j) (unchecked-add at l)))
        (mmap/i32! (unchecked-add (unchecked-add b kdata) (bit-shift-left n 2)) at)))
    (loop [q (unchecked-add (unchecked-add b kby) kbytes)] (if (< q (unchecked-add b vstart)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil))
    (loop [j 0]
      (if (< j n)
        (let [s (unchecked-add tb (bit-shift-left (long (mmap/i32 (unchecked-add ix (bit-shift-left j 2)))) 5)) o (unchecked-add (unchecked-add b vstart) (unchecked-multiply 40 j))]
          (mmap/i64! o 656419)
          (mmap/i64! (unchecked-add o 8) (mmap/i32 (unchecked-add s 4)))
          (mmap/i64! (unchecked-add o 16) (mmap/i64 (unchecked-add s 24)))
          (mmap/i64! (unchecked-add o 24) (mmap/i32 (unchecked-add s 8)))
          (mmap/i64! (unchecked-add o 32) (mmap/i32 (unchecked-add s 12)))
          (recur (unchecked-inc j)))
        nil))
    (mmap/u8! (unchecked-add b vecn) 34)
    (let [p0 (loop [p (unchecked-add (unchecked-add b vecn) 1) v n] (if (< v 128) (do (mmap/u8! p v) (unchecked-inc p)) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))]
      (loop [j 0 p p0] (if (< j n) (do (if wide (mmap/i32! p (unchecked-add vstart (unchecked-multiply 40 j))) (mmap/u16! p (unchecked-add vstart (unchecked-multiply 40 j)))) (recur (unchecked-inc j) (unchecked-add p ow))) nil)))
    (mmap/u8! (unchecked-add b root) 39)
    (let [p (loop [p (unchecked-add (unchecked-add b root) 1) v n] (if (< v 128) (do (mmap/u8! p v) (unchecked-inc p)) (do (mmap/u8! p (bit-or (bit-and v 127) 128)) (recur (unchecked-inc p) (unsigned-bit-shift-right v 7)))))]
      (if wide (do (mmap/i32! p 32) (mmap/i32! (unchecked-add p 4) vecn)) (do (mmap/u16! p 32) (mmap/u16! (unchecked-add p 2) vecn)))
      (loop [q (unchecked-add p (bit-shift-left ow 1))] (if (< q (unchecked-add b len)) (do (mmap/u8! q 0) (recur (unchecked-inc q))) nil)))
    (vs.core/flat-map chunk order)))))
