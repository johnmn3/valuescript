| probe | operation | ns/op (min plain) | ns/op (min, -C inlining=y) | B allocated/op | B kept/op | blocks alloc/freed by class (first run) | result | plain runs | plain spread |
|---|---|---|---|---|---|---|---|---|---|
| calls | loop: int add (rung) | 0.9 | 0.9 | 0.0 | 0.0 | c3:3/4 c4:4/4 c5:14/13 c7:4/6 | 600000 | 3 | 89% |
| calls | loop: double add (rung) | 9.2 | 5.9 | 0.0 | 0.0 | c3:4/6 c4:4/4 c5:15/14 c7:4/6 | 300000.0 | 3 | 78% |
| calls | call0 template (inlined) + sum | 0.9 | 0.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:14/13 c7:4/6 | 1400000 | 3 | 89% |
| calls | call1 identity template (inlined) + sum | 1.1 | 1.0 | 0.3 | 0.3 | c3:4/6 c4:4/4 c5:14/13 c7:4/6 c15:+65536B | 19999900000 | 3 | 82% |
| calls | call0 real, pure callee, result nil-tested | 23.4 | 15.7 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 81% |
| calls | call0 real answering 0 + boxed sum (no fresh box) | 0.7 | 0.6 | 0.0 | 0.0 | c3:2/5 c4:4/4 c5:13/12 c7:4/6 | 0 | 3 | 71% |
| calls | call0 real answering 7 + boxed sum (sum past 4096) | 0.9 | 0.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:14/13 c7:4/6 | 1400000 | 3 | 67% |
| calls | call0 real, callee opens a scope, nil-tested | 62.8 | 40.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 69% |
| calls | call1 identity, small int arg, nil-tested | 24.4 | 16.1 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 78% |
| calls | call1 identity, int arg past 4096, nil-tested | 508 | 345 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 9% |
| calls | call1 identity, small arg + boxed sum | 0.9 | 0.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:14/13 c7:4/6 | 102187360 | 3 | 122% |
| calls | call1 (+ x 1) small, nil-tested | 47.2 | 30.9 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 1% |
| calls | call1 (+ x 100000), nil-tested | 800 | 513 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 8% |
| calls | call1 answering the double 1.5, nil-tested | 841 | 527 | 192 | 0.0 | c3:400006/400007 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 12% |
| calls | call1 answering the double 1.5 + double sum | 1806 | 1250 | 224 | 0.0 | c3:600003/600005 c4:4/4 c5:200016/200015 c7:4/6 | 300000.0 | 3 | 39% |
| calls | call1 (* 1.5 x), nil-tested | 1502 | 748 | 224 | 0.0 | c3:600003/600005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 8% |
| calls | call1 (* 1.5 x) + double sum | 2270 | 1473 | 256 | 0.0 | c3:800003/800005 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 23% |
| calls | closure (fn [x] x) through a param, nil-tested | 656 | 371 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 6% |
| calls | closure (fn [x] (+ x k)) through a param, nil-tested | 702 | 406 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 10% |
| calls | protocol method/0 on a fixed-layout deftype, nil-tested | 644 | 404 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 7% |
| calls | protocol method/1 on a fixed-layout deftype, nil-tested | 684 | 441 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 10% |
| calls | protocol method/0 on a fixed-layout deftype + sum | 1601 | 1128 | 160 | 0.0 | c3:199183/199185 c4:4/4 c5:200016/200015 c7:4/6 | 1000000 | 3 | 29% |
| calls | protocol method/0 on a map deftype, nil-tested | 728 | 460 | 128 | 0.0 | c3:3/5 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 30% |
| reads | nth of a vector of longs, nil-tested | 723 | 502 | 157 | 0.0 | c3:195907/195908 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 11% |
| reads | nth of a vector of longs + boxed sum | 1554 | 1168 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 20% |
| reads | nth of a vector of doubles, nil-tested | 962 | 679 | 159 | 0.0 | c3:195910/195911 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 32% |
| reads | nth of a vector of doubles + double sum | 1812 | 1354 | 191 | 0.0 | c3:395907/395909 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 4% |
| reads | (v i) vector as a fn, nil-tested | 1124 | 806 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 10% |
| reads | (get v i) of a vector, nil-tested | 1054 | 719 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 58% |
| reads | (get m :score) 4-key map, nil-tested | 4585 | 3562 | 992 | 0.0 | c3:1000003/1000005 c4:600004/600004 c5:1000016/1000014 c7:4/6 | 200000 | 3 | 7% |
| reads | (:score m) 4-key map, nil-tested | 4679 | 3287 | 992 | 0.0 | c3:1000003/1000005 c4:600004/600004 c5:1000016/1000014 c7:4/6 | 200000 | 3 | 29% |
| reads | (m :score) 4-key map, nil-tested | 4191 | 3337 | 864 | 0.0 | c3:1000003/1000005 c4:600004/600004 c5:800016/800014 c7:4/6 | 200000 | 3 | 13% |
| reads | (:score m) 4-key map + double sum | 5566 | 4292 | 1024 | 0.0 | c3:1200003/1200005 c4:600004/600004 c5:1000016/1000015 c7:4/6 | 500000.0 | 3 | 21% |
| reads | (:id m) 4-key map (small int), nil-tested | 3709 | 2446 | 736 | 0.0 | c3:1000003/1000005 c4:600004/600004 c5:600016/600014 c7:4/6 | 200000 | 3 | 21% |
| reads | (:id m) 4-key map + boxed sum | 4771 | 4134 | 896 | 0.0 | c3:1199417/1199419 c4:600004/600004 c5:799431/799430 c7:4/6 | 1400000 | 3 | 19% |
| reads | struct float64 field, nil-tested | 617 | 577 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 5% |
| reads | struct float64 field + double sum | 1586 | 1065 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200015 c7:4/6 | 500000.0 | 3 | 25% |
| reads | struct int32 field, nil-tested | 4099 | 2952 | 512 | 0.0 | c3:400003/400005 c4:200004/200004 c5:600016/600014 c7:4/6 | 200000 | 3 | 15% |
| reads | struct int32 field + sum | 5338 | 3821 | 672 | 0.0 | c3:599417/599419 c4:200004/200004 c5:799431/799430 c7:4/6 | 1400000 | 3 | 18% |
| reads | struct boolean field as an if test | 70.3 | 33.0 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 57% |
| reads | unhinted deftype field, nil-tested | 67.9 | 40.5 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:16/14 c7:4/6 | 200000 | 3 | 81% |
| reads | unhinted deftype field + double sum | 1205 | 888 | 160 | 0.0 | c3:200003/200005 c4:4/4 c5:200016/200015 c7:4/6 | 500000.0 | 3 | 38% |
| reads | (.-score (nth v i)) struct in a vector + double sum | 2210 | 1712 | 223 | 0.0 | c3:595907/595909 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 31% |
| reads | (:score (nth v i)) map in a vector + double sum | 6760 | 5422 | 1183 | 0.0 | c3:1395907/1395909 c4:600004/600004 c5:1200016/1200015 c7:4/6 | 1.5328104E8 | 3 | 15% |
| misc | aget int-array, nil-tested | 642 | 504 | 157 | 0.0 | c3:195907/195908 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 22% |
| misc | aget int-array + sum | 1462 | 1494 | 191 | 0.0 | c3:395815/395817 c4:4/4 c5:199925/199924 c7:4/6 | 102187360 | 3 | 37% |
| misc | aget double-array, nil-tested | 881 | 659 | 159 | 0.0 | c3:195910/195911 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 12% |
| misc | aget double-array + double sum | 1760 | 1355 | 191 | 0.0 | c3:395907/395909 c4:4/4 c5:200016/200015 c7:4/6 | 1.5328104E8 | 3 | 16% |
| misc | aset int-array, small value | 1485 | 999 | 188 | 0.0 | c3:391810/391813 c4:4/4 c5:195917/195916 c7:4/6 | 0 | 3 | 9% |
| misc | aset int-array, value past 4096 | 3532 | 2778 | 543 | 31.9 | c3:991810/791813 c4:4/4 c5:600013/600012 c7:4/6 | 0 | 3 | 10% |
| misc | aset double-array, 2.5 | 3247 | 2597 | 351 | 31.9 | c3:595906/395909 c4:4/4 c5:400013/400012 c7:4/6 | 0 | 3 | 16% |
| misc | alength + sum | 1344 | 1026 | 160 | 0.0 | c3:199999/200001 c4:4/4 c5:200013/200012 c7:4/6 | 204800000 | 3 | 4% |
| misc | .charCodeAt + sum (rung) | 11.1 | 7.3 | 0.0 | 0.0 | c3:3/5 c4:4/4 c5:15/14 c7:4/6 | 20100000 | 3 | 2% |
| misc | .charCodeAt, nil-tested | 617 | 423 | 157 | 0.0 | c3:195907/195909 c4:4/4 c5:195920/195918 c7:4/6 | 200000 | 3 | 3% |
| misc | .-length + sum | 1591 | 1312 | 192 | 0.0 | c3:400002/400004 c4:4/4 c5:200016/200015 c7:4/6 | 12800000000 | 3 | 25% |
| misc | count of a string + sum | 2368 | 1783 | 320 | 0.0 | c3:400002/400004 c4:4/4 c5:400016/400015 c7:4/6 | 12800000000 | 3 | 52% |
| misc | seq step: first + next over a 20,000 vector, nil-tested | 5037 | 4071 | 837 | 88.7 | c3:38282/38284 c4:31878/14394 c5:88418/87902 c7:3754/2726 | 20000 | 3 | 2% |
| misc | seq step: first + next + boxed sum | 6156 | 4904 | 869 | 88.7 | c3:58190/58192 c4:31878/14394 c5:88417/87901 c7:3754/2726 | 199990000 | 3 | 3% |
| misc | first of a vector, nil-tested | 2079 | 1337 | 192 | 0.0 | c3:400003/400005 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 9% |
| misc | count of a vector + sum | 2694 | 2039 | 320 | 0.0 | c3:400002/400004 c4:4/4 c5:400016/400015 c7:4/6 | 4000000000 | 3 | 21% |
| misc | [i] one-item vector built and dropped | 1445 | 999 | 1311 | 0.0 | c3:195907/195909 c4:4/4 c5:200016/200014 c7:400004/400006 | 200000 | 3 | 6% |
| misc | (identity (+ i 100000)) one fresh box | 1020 | 678 | 223 | 0.0 | c3:595907/595909 c4:4/4 c5:200016/200014 c7:4/6 | 200000 | 3 | 2% |
