// fannkuch-redux — Track 1 (optional row). Variant:
// rules-faithful. The Benchmarks Game task per the C
// reference's spec: rotation-counter permutation order,
// prefix flips until the first element is 1, alternating
// checksum, maximum flips.

fn main() {
    let n: usize = std::env::args()
        .nth(1)
        .map(|a| a.parse().unwrap())
        .unwrap_or(7);
    let mut perm: Vec<i32> = (0..n as i32).collect();
    let mut work: Vec<i32> = vec![0; n];
    let mut count: Vec<usize> = vec![0; n];
    let mut checksum: i64 = 0;
    let mut maxflips: i64 = 0;
    let mut sign: i64 = 1;
    loop {
        let first = perm[0];
        if first != 0 {
            work.copy_from_slice(&perm);
            let mut flips: i64 = 0;
            let mut f = first as usize;
            while f != 0 {
                work[..=f].reverse();
                flips += 1;
                f = work[0] as usize;
            }
            checksum += sign * flips;
            if flips > maxflips {
                maxflips = flips;
            }
        }
        sign = -sign;
        let mut i = 1usize;
        loop {
            let head = perm[0];
            for k in 0..i {
                perm[k] = perm[k + 1];
            }
            perm[i] = head;
            count[i] += 1;
            if count[i] <= i {
                break;
            }
            count[i] = 0;
            i += 1;
            if i >= n {
                println!("checksum = {}", checksum);
                println!("Pfannkuchen({}) = {}", n, maxflips);
                return;
            }
        }
    }
}
