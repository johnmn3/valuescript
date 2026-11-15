// sawtooth-churn — Lane C Track 3 port. Variant: rules-faithful
// (to the parameter card in ../README.md, also published in the lane
// STATUS 2026-10-25).
//
// One shared xorshift32 stream; draw order per object: size, payload,
// keep (k mod 16 < 3). Each round's kept objects form the retained
// structure; the previous round's is dropped whole after the new one
// is built and checksummed.

struct Rng(u32);

impl Rng {
    fn next(&mut self) -> u32 {
        let mut s = self.0;
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        self.0 = s;
        s
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let rounds: i64 = args.get(1).and_then(|a| a.parse().ok()).unwrap_or(24);
    let burst: i64 = args.get(2).and_then(|a| a.parse().ok()).unwrap_or(200_000);
    let mut rng = Rng(0x9E37_79B9);

    let mut prev: Vec<Vec<u32>> = Vec::new();

    for r in 0..rounds {
        let mut retained: Vec<Vec<u32>> = Vec::new();
        let mut total_words: i64 = 0;
        for _ in 0..burst {
            let u = rng.next();
            let c = u % 100;
            let words = if c < 70 {
                2 + ((u >> 8) % 3)
            } else if c < 95 {
                8 + ((u >> 8) % 24)
            } else {
                64 + ((u >> 8) % 64)
            };
            let mut payload: Vec<u32> = Vec::with_capacity(words as usize);
            for _ in 0..words {
                payload.push(rng.next());
            }
            let k = rng.next();
            if (k & 15) < 3 {
                total_words += words as i64;
                retained.push(payload);
            }
        }
        let mut h: u32 = 2166136261;
        for obj in &retained {
            for &w in obj {
                h ^= w;
                h = h.wrapping_mul(16777619);
            }
        }
        println!(
            "round {} retained {} words {} checksum {:08x}",
            r,
            retained.len(),
            total_words,
            h
        );
        prev = retained; // previous round's structure drops here, whole
    }
    println!("done rounds={} objects={}", rounds, rounds * burst);
}
