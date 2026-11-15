// fasta — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference (../c/fasta.c) byte for byte at the same n: LCG draws
// are IEEE doubles, cumulative tables built by successive addition
// in table order.

use std::io::Write;

const ALU: &str = concat!(
    "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG",
    "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA",
    "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT",
    "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA",
    "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG",
    "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC",
    "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA"
);

struct Rng(i32);

impl Rng {
    fn random(&mut self) -> f64 {
        self.0 = (self.0 * 3877 + 29573) % 139968;
        self.0 as f64 / 139968.0
    }
}

fn cumulative(t: &[(u8, f64)]) -> Vec<(u8, f64)> {
    let mut sum = 0.0f64;
    t.iter()
        .map(|&(c, p)| {
            sum += p;
            (c, sum)
        })
        .collect()
}

fn pick(t: &[(u8, f64)], r: f64) -> u8 {
    for &(c, p) in t {
        if r < p {
            return c;
        }
    }
    t[t.len() - 1].0
}

fn main() {
    let n: usize = std::env::args()
        .nth(1)
        .and_then(|a| a.parse().ok())
        .unwrap_or(1000);
    let iub = cumulative(&[
        (b'a', 0.27), (b'c', 0.12), (b'g', 0.12), (b't', 0.27),
        (b'B', 0.02), (b'D', 0.02), (b'H', 0.02), (b'K', 0.02),
        (b'M', 0.02), (b'N', 0.02), (b'R', 0.02), (b'S', 0.02),
        (b'V', 0.02), (b'W', 0.02), (b'Y', 0.02),
    ]);
    let homo = cumulative(&[
        (b'a', 0.3029549426680),
        (b'c', 0.1979883004921),
        (b'g', 0.1975473066391),
        (b't', 0.3015094502008),
    ]);
    let out = std::io::stdout();
    let mut w = std::io::BufWriter::new(out.lock());
    let mut rng = Rng(42);

    w.write_all(b">ONE Homo sapiens alu\n").unwrap();
    {
        let alu = ALU.as_bytes();
        let mut count = 2 * n;
        let mut pos = 0usize;
        while count > 0 {
            let take = count.min(60);
            for _ in 0..take {
                w.write_all(&[alu[pos]]).unwrap();
                pos = (pos + 1) % alu.len();
            }
            w.write_all(b"\n").unwrap();
            count -= take;
        }
    }
    w.write_all(b">TWO IUB ambiguity codes\n").unwrap();
    write_random(&mut w, &mut rng, &iub, 3 * n);
    w.write_all(b">THREE Homo sapiens frequency\n").unwrap();
    write_random(&mut w, &mut rng, &homo, 5 * n);
}

fn write_random(w: &mut impl Write, rng: &mut Rng, t: &[(u8, f64)], mut count: usize) {
    while count > 0 {
        let take = count.min(60);
        let mut line = Vec::with_capacity(take);
        for _ in 0..take {
            let r = rng.random();
            line.push(pick(t, r));
        }
        w.write_all(&line).unwrap();
        w.write_all(b"\n").unwrap();
        count -= take;
    }
}
