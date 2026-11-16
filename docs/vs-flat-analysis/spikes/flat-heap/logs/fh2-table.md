| row | n | ns/op: plain 1 · plain 2 · inliner | B alloc/op | B kept/op | blocks/op | answer |
|---|---:|---:|---:|---:|---:|---|
| FIRST hash of a fresh 10,000-map vector | 1 | 224,249,139.0 · 228,381,065.0 · 142,094,753.0 | 62,651,712.0 | 704.0 | 460,216.00 | 190477616 |
| SECOND hash of the same vector | 1 | 4,767.0 · 5,157.0 · 8,778.0 | 4,704.0 | -2,496.0 | 30.00 | 190477616 |
| FIRST = of two separately built 10,000-map vectors | 1 | 4,646,155.0 · 4,781,395.0 · 2,711,844.0 | 19,296.0 | -2,688.0 | 61.00 | 1 |
| SECOND = of the same two vectors | 1 | 4,468,101.0 · 4,681,383.0 · 2,569,568.0 | 8,544.0 | -2,688.0 | 54.00 | 1 |
| sha256 of a 65,536-B leaf (kernel row) | 200 | 318,240.5 · 325,781.5 · 330,119.4 | 277.6 | -13.4 | 3.12 | 200 |
| sha256 of a 160,000-B leaf (kernel row) | 100 | 779,255.1 · 843,657.8 · 1,291,570.6 | 299.2 | -26.8 | 3.24 | 100 |
| reset! of an atom between two 65,536-B leaf chunks (per reset!) | 100 | 660,984.0 · 671,717.8 · 856,653.1 | 2,155.2 | -26.8 | 22.24 | 200 |
| reset! of an atom between two 7/8-byte strings (per reset!) | 2,000 | 8,680.2 · 9,100.0 · 7,744.4 | 1,474.1 | -1.3 | 17.01 | 4000 |
| reset! of an atom between two 3-item vectors (per reset!) | 2,000 | 11,146.5 · 11,821.3 · 10,354.3 | 2,114.1 | -1.3 | 22.01 | 4000 |
| reset! of an atom between two 10,000-map vectors (per reset!) | 2,000 | 11,076.0 · 11,323.4 · 13,722.1 | 2,114.1 | -1.3 | 22.01 | 4000 |
| assoc of a 65,536-B leaf chunk into a 1-key map | 200 | 329,112.6 · 338,304.7 · 597,545.2 | 2,229.6 | -13.4 | 15.12 | 200 |
| assoc of a 7-byte string into a 1-key map | 2,000 | 8,711.0 · 8,852.9 · 11,022.1 | 2,210.1 | -1.3 | 15.01 | 2000 |
| assoc of the 10,000-map vector into a 1-key map | 2,000 | 8,271.0 · 8,978.4 · 7,289.1 | 2,210.1 | -1.3 | 15.01 | 2000 |
| = of two separately built 10,000-map vectors (after the first) | 2,000 | 5,028,936.0 · 4,826,527.1 · 2,653,440.0 | 4,098.1 | -1.3 | 29.01 | 2000 |
| = of two 65,536-B leaf chunks with equal bytes | 200 | 381.4 · 703.1 · 222.1 | 21.6 | -13.4 | 0.12 | 0 |
| = of a 65,536-B leaf chunk with itself | 2,000 | 46.9 · 50.6 · 37.2 | 2.1 | -1.3 | 0.01 | 2000 |
| hash of the 10,000-map vector (after the first) | 2,000 | 625.0 · 619.2 · 373.3 | 162.1 | -1.3 | 2.01 | 2000 |
| pack walk in .vs: 10,000 maps read (4 keys) and appended to one leaf | 10,000 | 20,570.7 · 20,489.7 · 15,712.4 | 3,681.9 | 15.7 | 55.77 | 1 |
| assoc-in of one field of one of 10,000 maps (persistent path copy) | 500 | 90,059.6 · 68,331.8 · 79,099.9 | 19,832.8 | -5.3 | 109.55 | 500 |
| swap! assoc-in of one field of one of 10,000 maps held by an atom | 500 | 133,162.6 · 77,817.4 · 84,475.9 | 20,201.5 | 1,639.4 | 109.73 | 500 |
| append of one 16-B row and a root word into a buffer (memory arms) | 20,000 | 27.1 · 16.5 · 13.9 | 0.2 | -0.1 | 0.00 | 20000 |
