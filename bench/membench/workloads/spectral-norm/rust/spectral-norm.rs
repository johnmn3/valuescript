// spectral-norm — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Float protocol:
// same operations, same order as the C reference (naive loops, j
// ascending; see ../c/spectral-norm.c).

fn a(i: usize, j: usize) -> f64 {
    let ij = i + j;
    1.0 / ((ij * (ij + 1)) / 2 + i + 1) as f64
}

fn multiply_av(v: &[f64], out: &mut [f64]) {
    let n = v.len();
    for i in 0..n {
        let mut sum = 0.0f64;
        for j in 0..n {
            sum += a(i, j) * v[j];
        }
        out[i] = sum;
    }
}

fn multiply_atv(v: &[f64], out: &mut [f64]) {
    let n = v.len();
    for i in 0..n {
        let mut sum = 0.0f64;
        for j in 0..n {
            sum += a(j, i) * v[j];
        }
        out[i] = sum;
    }
}

fn multiply_ata_v(v: &[f64], out: &mut [f64], tmp: &mut [f64]) {
    multiply_av(v, tmp);
    multiply_atv(tmp, out);
}

fn main() {
    let n: usize = std::env::args()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(5500);
    let mut u = vec![1.0f64; n];
    let mut v = vec![0.0f64; n];
    let mut tmp = vec![0.0f64; n];

    for _ in 0..10 {
        multiply_ata_v(&u, &mut v, &mut tmp);
        multiply_ata_v(&v, &mut u, &mut tmp);
    }

    let mut uv = 0.0f64;
    let mut vv = 0.0f64;
    for i in 0..n {
        uv += u[i] * v[i];
        vv += v[i] * v[i];
    }
    println!("{:.9}", (uv / vv).sqrt());
}
