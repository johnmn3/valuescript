// regex-redux — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful (hand-rolled
// matcher — see note). Must match the C reference byte for byte.
//
// NOTE: Rust's std has no regex and no regex crate is vendored on
// this box, so the nine patterns are matched by a tiny hand-rolled
// engine: a pattern is alternatives of single-character tokens
// (literal or [class]) — all the published patterns use only that
// syntax. Matching is leftmost-first, non-overlapping; for these
// patterns the alternatives are mutually exclusive at any start
// position and fixed-length, so the counts equal any standard
// engine's (the C reference uses POSIX regexec; see README).
//
// The patterns are parsed from their published text below, not
// re-encoded by hand.

use std::io::Read;

const PATTERNS: [&str; 9] = [
    "agggtaaa|tttaccct",
    "[cgt]gggtaaa|tttaccc[acg]",
    "a[act]ggtaaa|tttacc[agt]t",
    "ag[act]gtaaa|tttac[agt]ct",
    "agg[act]taaa|ttta[agt]cct",
    "aggg[acg]aaa|ttt[cgt]ccct",
    "agggt[cgt]aa|tt[acg]accct",
    "agggta[cgt]a|t[acg]taccct",
    "agggtaa[cgt]|[acg]ttaccct",
];

#[derive(Clone)]
enum Tok {
    Lit(u8),
    Class(Vec<u8>),
}

fn parse_pattern(pat: &str) -> Vec<Vec<Tok>> {
    let b = pat.as_bytes();
    let mut alts = Vec::new();
    let mut cur = Vec::new();
    let mut i = 0;
    while i < b.len() {
        match b[i] {
            b'|' => {
                alts.push(std::mem::take(&mut cur));
                i += 1;
            }
            b'[' => {
                let start = i + 1;
                let mut end = start;
                while b[end] != b']' {
                    end += 1;
                }
                cur.push(Tok::Class(b[start..end].to_vec()));
                i = end + 1;
            }
            c => {
                cur.push(Tok::Lit(c));
                i += 1;
            }
        }
    }
    alts.push(cur);
    alts
}

fn alt_matches(toks: &[Tok], s: &[u8], at: usize) -> bool {
    if at + toks.len() > s.len() {
        return false;
    }
    toks.iter().enumerate().all(|(j, t)| match t {
        Tok::Lit(c) => s[at + j] == *c,
        Tok::Class(cs) => cs.contains(&s[at + j]),
    })
}

fn count_matches(alts: &[Vec<Tok>], s: &[u8]) -> usize {
    let mut n = 0;
    let mut i = 0;
    while i < s.len() {
        let mut matched = None;
        for alt in alts {
            if alt_matches(alt, s, i) {
                matched = Some(alt.len());
                break;
            }
        }
        match matched {
            Some(len) => {
                n += 1;
                i += len;
            }
            None => i += 1,
        }
    }
    n
}

fn replacement(c: u8) -> Option<&'static str> {
    match c {
        b'B' | b'b' => Some("(C|G|T)"),
        b'D' | b'd' => Some("(A|G|T)"),
        b'H' | b'h' => Some("(A|C|T)"),
        b'K' | b'k' => Some("(G|T)"),
        b'M' | b'm' => Some("(A|C)"),
        b'N' | b'n' => Some("(A|C|G|T)"),
        b'R' | b'r' => Some("(A|G)"),
        b'S' | b's' => Some("(C|G)"),
        b'U' | b'u' => Some("(T)"),
        b'V' | b'v' => Some("(A|C|G)"),
        b'W' | b'w' => Some("(A|T)"),
        b'Y' | b'y' => Some("(C|T)"),
        _ => None,
    }
}

fn main() {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input).unwrap();

    let mut seq: Vec<u8> = Vec::new();
    let mut in_desc = false;
    for &c in &input {
        if c == b'\n' {
            in_desc = false;
        } else if c == b'>' {
            in_desc = true;
        } else if !in_desc {
            seq.push(c);
        }
    }

    for pat in PATTERNS {
        let alts = parse_pattern(pat);
        println!("{} {}", pat, count_matches(&alts, &seq));
    }

    let replaced_len: usize = seq
        .iter()
        .map(|&c| replacement(c).map_or(1, |r| r.len()))
        .sum();
    println!("\n{}\n{}\n{}", input.len(), seq.len(), replaced_len);
}
