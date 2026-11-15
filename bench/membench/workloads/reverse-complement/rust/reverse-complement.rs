// reverse-complement — Benchmarks Game task, from the published
// spec. Lane C Track 1 port. Variant: rules-faithful. Must match
// the C reference (../c/reverse-complement.c) byte for byte on the
// same input.

use std::io::{Read, Write};

fn comp_table() -> [u8; 256] {
    let mut t = [0u8; 256];
    for i in 0..256 {
        t[i] = i as u8;
    }
    let pairs: &[(u8, u8)] = &[
        (b'A', b'T'), (b'a', b'T'), (b'B', b'V'), (b'b', b'V'),
        (b'C', b'G'), (b'c', b'G'), (b'D', b'H'), (b'd', b'H'),
        (b'H', b'D'), (b'h', b'D'), (b'K', b'M'), (b'k', b'M'),
        (b'M', b'K'), (b'm', b'K'), (b'N', b'N'), (b'n', b'N'),
        (b'R', b'Y'), (b'r', b'Y'), (b'S', b'S'), (b's', b'S'),
        (b'T', b'A'), (b't', b'A'), (b'U', b'A'), (b'u', b'A'),
        (b'V', b'B'), (b'v', b'B'), (b'W', b'W'), (b'w', b'W'),
        (b'Y', b'R'), (b'y', b'R'),
    ];
    for &(from, to) in pairs {
        t[from as usize] = to;
    }
    t
}

fn flush(out: &mut impl Write, header: &[u8], seq: &[u8], comp: &[u8; 256]) {
    if header.is_empty() && seq.is_empty() {
        return;
    }
    out.write_all(header).unwrap();
    out.write_all(b"\n").unwrap();
    let mut i = seq.len();
    while i > 0 {
        let take = i.min(60);
        let mut line = Vec::with_capacity(take + 1);
        for j in 0..take {
            line.push(comp[seq[i - 1 - j] as usize]);
        }
        line.push(b'\n');
        out.write_all(&line).unwrap();
        i -= take;
    }
}

fn main() {
    let comp = comp_table();
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input).unwrap();
    let out = std::io::stdout();
    let mut w = std::io::BufWriter::new(out.lock());

    let mut header: Vec<u8> = Vec::new();
    let mut seq: Vec<u8> = Vec::new();
    for line in input.split(|&b| b == b'\n') {
        if line.first() == Some(&b'>') {
            flush(&mut w, &header, &seq, &comp);
            header = line.to_vec();
            seq.clear();
        } else {
            seq.extend_from_slice(line);
        }
    }
    flush(&mut w, &header, &seq, &comp);
}
