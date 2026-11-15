// kostya-matmul — Track 2 port of vs/bench/kostya/matmul.js.
// Variant: rules-faithful — the original's algorithm verbatim
// (flat row-major, B transposed, dot products k ascending).

fn mat_gen(n: usize, seed: f64) -> Vec<f64> {
    let mut m = vec![0.0f64; n * n];
    let tmp = seed / n as f64 / n as f64;
    for i in 0..n {
        for j in 0..n {
            m[i * n + j] = tmp * (i as f64 - j as f64) * (i as f64 + j as f64);
        }
    }
    m
}

fn mat_mul(a: &[f64], b: &[f64], n: usize) -> Vec<f64> {
    let mut c = vec![0.0f64; n * n];
    let mut bt = vec![0.0f64; n * n];
    for i in 0..n {
        for j in 0..n {
            bt[i * n + j] = b[j * n + i];
        }
    }
    for i in 0..n {
        let row_a = i * n;
        for j in 0..n {
            let row_bt = j * n;
            let mut sum = 0.0f64;
            for k in 0..n {
                sum += a[row_a + k] * bt[row_bt + k];
            }
            c[row_a + j] = sum;
        }
    }
    c
}

fn calc(n_in: usize) -> (f64, f64) {
    let n = n_in >> 1 << 1;
    let a = mat_gen(n, 1.0);
    let b = mat_gen(n, 2.0);
    let c = mat_mul(&a, &b, n);
    let mut sum = 0.0f64;
    for &x in c.iter() {
        sum += x;
    }
    (c[(n / 2) * n + (n / 2)], sum)
}

fn main() {
    let n: usize = std::env::args()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(1500);
    let (center, sum) = calc(n);
    println!("center {:.10}", center);
    println!("sum {:.10}", sum);
}
