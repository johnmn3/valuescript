;; THE LINE ARM (the direct fold walk's arm A', 2026-11-14): a source that is a LineRange — a chunk the fold engine cut
;; from a text's ONE leaf (core.vs prog-h-line-chunks), reached through vs.core/prog-h-line-parts' door — is walked by
;; byte offset, F1's arm-1 idiom (-f1-helper): the leaf's byte base computed once ((long (+ (rt-addr leaf) 24))), each
;; line's end found by a byte scan of the loop's own (the first \n at or past the line's start before hi, else hi; a \r
;; before that \n left out — line-range-eol / line-range-line's rule), the line made by vs.core/bw-view. The rows are
;; the LineRange's seq walk's, in its order. The chunk's lines were never split on the caller, so the split is each
;; worker's own. The deopt continues from the row it stopped at over the LineRange of the rows left (lo = that row's
;; start), a seq of its lines for the generic step.
;; MEASURED on pair 23818e80 (2026-11-14, 500,000 rows, one thread): the first body called vs.core/line-range-eol and
;; vs.core/line-range-line once a line — 5.8 µs and 2.3 µs a call from this frame; the scan as a byte loop is 21 ms for
;; the 500,000 lines (probes/proto/proto1.vs, P2b).
;; rg = -agg-loop's [detail kinds fns tab k tier splice]; sv = [lp x] (AT MOST 7 FIXED PARAMS, see -agg-extract-3)
;; SPELLING: the base binding, the scan loop and the \r test are written with the bare names -f1-helper writes
;; (long, +, <, =, inc, dec; vs.core/rt-addr, mmap/u8): the kernel's byte-window pass reads a window intro and a scan
;; loop by their callees' names (program_runtime.vs bw_intro, bw_scan: "the bare and vs.core spellings"), and the
;; clojure.core/ spellings this arm first wrote are neither. -agg-core-shadowed? already refuses a unit that rebinds one.
(defn- -agg-line-byte [base off]
  (-list2 (vs.reader-host/sym "u8" "mmap") (-list3 (-sym "+") base off)))
(defn- -agg-line-arm [rg site wrapped helper sv]
  (let [kinds (-fnth rg 1) fns (-fnth rg 2) tab (-fnth rg 3) k (-fnth rg 4)
        lp (-fnth sv 0) x (-fnth sv 1)
        lf (-agg-t "lf" k) lhi (-agg-t "lhi" k) llim (-agg-t "llim" k) p (-agg-t "lpos" k) le (-agg-t "lle" k)
        base (-agg-t "lbase" k) q (-agg-t "lq" k) ce (-agg-t "lce" k)
        finish (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab))
        scan (-list3 (-sym "loop") (-vec2 q p)
                     (-list4 (-sym "if") (-list3 (-sym "<") q lhi)
                             (-list4 (-sym "if") (-list3 (-sym "=") (-agg-line-byte base q) 10)
                                     q
                                     (-list2 (-sym "recur") (-list2 (-sym "inc") q)))
                             lhi))
        cr (-list4 (-sym "if") (-list3 (-sym "<") le lhi)
                   (-list4 (-sym "if") (-list3 (-sym "<") p le)
                           (-list4 (-sym "if")
                                   (-list3 (-sym "=") (-agg-line-byte base (-list2 (-sym "dec") le)) 13)
                                   (-list2 (-sym "dec") le)
                                   le)
                           le)
                   le)
        row (-agg-row rg
                      (-vec3 (-agg-deopt-form site kinds fns tab wrapped
                                              (-list5 (vs.reader-host/sym "line-range" "vs.core") lf p lhi llim))
                             (-list2 (-sym "recur") (-list2 (-sym "inc") le))
                             helper)
                      0 x)]
    (-list3 (-sym "let")
            (-make-vector
              (-acc-push (-acc-push (-acc6 lf (-list3 (-core-sym "nth") lp 0)
                                           base (-list2 (-sym "long")
                                                        (-list3 (-sym "+")
                                                                (-list2 (vs.reader-host/sym "rt-addr" "vs.core") lf)
                                                                24))
                                           lhi (-list2 (-sym "long") (-list3 (-core-sym "nth") lp 2)))
                                    llim)
                         (-list2 (-sym "long") (-list3 (-core-sym "nth") lp 3))))
            (-list3 (-sym "loop") (-vec2 p (-list2 (-core-sym "long") (-list3 (-core-sym "nth") lp 1)))
                    (-list4 (-sym "if") (-list3 (-core-sym "<") p llim)
                            (-list3 (-sym "let")
                                    (-vec6 le scan ce cr x (-list4 (vs.reader-host/sym "bw-view" "vs.core") lf p ce))
                                    row)
                            finish)))))

;; the P1 loop over the site's source: the LINE arm (a LineRange chunk, -agg-line-arm above), the WINDOW arm (O2.2,
;; -agg-window-arm above: a partition-all chunk over a vector or a kernel VEC, through vs.core/rt-window-parts),
;; then an indexed arm and a seq arm.
;; cf = [kinds fns src wrapped splice] (5 items; splice -agg-splice-of's descriptor or nil, carried as rg's seventh item
;; into the row of all four arms — line, window, indexed, seq), passed through by agg-emit-site (AT MOST
;; 7 FIXED PARAMS, see -agg-extract-3)
(defn- -agg-loop [site detail cf k tier helper]
  (let [kinds (-fnth cf 0)
        fns (-fnth cf 1)
        src (-fnth cf 2)
        wrapped (-fnth cf 3)
        tab (-agg-t "tab" k)
        s (-agg-t "s" k)
        n (-agg-t "n" k)
        i (-agg-t "i" k)
        c (-agg-t "c" k)
        x (-agg-t "x" k)
        wp (-agg-t "wp" k)
        lp (-agg-t "lp" k)
        rg (-make-vector (-acc-push (-acc6 detail kinds fns tab k tier) (-fnth cf 4)))
        idx-row (-agg-row rg
                          (-vec3 (-agg-deopt-form site kinds fns tab wrapped
                                                  (-list3 (-core-sym "drop") i s))
                                 (-list2 (-sym "recur") (-list2 (-core-sym "inc") i))
                                 helper)
                          0 x)
        seq-row (-agg-row rg
                          (-vec3 (-agg-deopt-form site kinds fns tab wrapped c)
                                 (-list2 (-sym "recur") (-list2 (-core-sym "next") c))
                                 helper)
                          0 x)]
    (-list3 (-sym "let") (-vec2 s src)
            (-list3 (-sym "let") (-vec2 lp (-list2 (vs.reader-host/sym "prog-h-line-parts" "vs.core") s))
            (-list4 (-sym "if") lp
                    (-agg-line-arm rg site wrapped helper (-vec2 lp x))
            (-list3 (-sym "let") (-vec2 wp (-list2 (vs.reader-host/sym "rt-window-parts" "vs.core") s))
            (-list4 (-sym "if") wp
                    (-agg-window-arm rg site wrapped helper (-vec2 wp x))
            (-list4 (-sym "if")
                    (-list2 (vs.reader-host/sym "rt-indexed?" "vs.core") s)
                    (-list3 (-sym "let")
                            (-vec2 n (-list2 (-core-sym "count") s))
                            (-list3 (-sym "loop") (-vec2 i 0)
                                    (-list4 (-sym "if")
                                            (-list3 (-core-sym "<") i n)
                                            (-list3 (-sym "let")
                                                    (-vec2 x
                                                           (-list3 (-core-sym "nth")
                                                                   s i))
                                                    idx-row)
                                            (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab)))))
                    (-list3 (-sym "loop") (-vec2 c (-list2 (-core-sym "seq") s))
                            (-list4 (-sym "if") c
                                    (-list3 (-sym "let")
                                            (-vec2 x
                                                   (-list2 (-core-sym "first") c))
                                            seq-row)
                                    (if wrapped (-agg-promote-form tab) (-list2 (-agg-pscr "to-transient!") tab))))))))))))
