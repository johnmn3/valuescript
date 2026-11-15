// k-nucleotide — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Must match the C
// reference byte for byte (sort: count desc, ties frame asc).

use std::collections::HashMap;
use std::io::Read;

fn extract_three(input: &str) -> String {
    let mut seq = String::new();
    let mut in_three = false;
    for line in input.split('\n') {
        if line.starts_with('>') {
            in_three = line.starts_with(">THREE");
        } else if in_three {
            seq.push_str(&line.to_uppercase());
        }
    }
    seq
}

fn print_table(seq: &[u8], k: usize) {
    let mut counts: HashMap<&[u8], i64> = HashMap::new();
    for i in 0..=(seq.len() - k) {
        *counts.entry(&seq[i..i + k]).or_insert(0) += 1;
    }
    let total = (seq.len() - k + 1) as f64;
    let mut entries: Vec<(&[u8], i64)> = counts.into_iter().collect();
    entries.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(b.0)));
    for (frame, count) in entries {
        println!(
            "{} {} {:.3}",
            std::str::from_utf8(frame).unwrap(),
            count,
            count as f64 / total * 100.0
        );
    }
    println!();
}

fn count_frame(seq: &[u8], frame: &[u8]) -> i64 {
    let mut n = 0;
    for i in 0..=(seq.len() - frame.len()) {
        if &seq[i..i + frame.len()] == frame {
            n += 1;
        }
    }
    n
}

fn main() {
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).unwrap();
    let seq = extract_three(&input);
    let bytes = seq.as_bytes();
    print_table(bytes, 1);
    print_table(bytes, 2);
    for frame in ["GGT", "GGTA", "GGTATT", "GGTATTTTAATT", "GGTATTTTAATTTATAGT"] {
        println!("{}\t{}", count_frame(bytes, frame.as_bytes()), frame);
    }
}
