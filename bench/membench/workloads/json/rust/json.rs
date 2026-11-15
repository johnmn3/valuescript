// json-parse-reserialize — Track 2. Variant: rules-faithful.
// Hand-rolled recursive-descent parser to an ordered DOM (Rust
// std has no JSON), aggregates, canonical serializer — the same
// design as the C reference (numbers keep their literal text).

use std::io::Read;

#[derive(Debug)]
enum Node {
    Null,
    Bool(bool),
    Num(String, f64),
    Str(String),
    Arr(Vec<Node>),
    Obj(Vec<(String, Node)>),
}

struct Parser<'a> {
    b: &'a [u8],
    i: usize,
}

impl<'a> Parser<'a> {
    fn ws(&mut self) {
        while self.i < self.b.len() && matches!(self.b[self.i], b' ' | b'\t' | b'\n' | b'\r') {
            self.i += 1;
        }
    }
    fn value(&mut self) -> Node {
        self.ws();
        match self.b[self.i] {
            b'{' => {
                self.i += 1;
                let mut pairs = Vec::new();
                self.ws();
                if self.b[self.i] == b'}' {
                    self.i += 1;
                    return Node::Obj(pairs);
                }
                loop {
                    self.ws();
                    let key = self.string();
                    self.ws();
                    assert_eq!(self.b[self.i], b':');
                    self.i += 1;
                    let val = self.value();
                    pairs.push((key, val));
                    self.ws();
                    match self.b[self.i] {
                        b',' => self.i += 1,
                        b'}' => {
                            self.i += 1;
                            return Node::Obj(pairs);
                        }
                        c => panic!("expected , or }} got {}", c as char),
                    }
                }
            }
            b'[' => {
                self.i += 1;
                let mut items = Vec::new();
                self.ws();
                if self.b[self.i] == b']' {
                    self.i += 1;
                    return Node::Arr(items);
                }
                loop {
                    let val = self.value();
                    items.push(val);
                    self.ws();
                    match self.b[self.i] {
                        b',' => self.i += 1,
                        b']' => {
                            self.i += 1;
                            return Node::Arr(items);
                        }
                        c => panic!("expected , or ] got {}", c as char),
                    }
                }
            }
            b'"' => Node::Str(self.string()),
            b't' => {
                assert!(self.b[self.i..].starts_with(b"true"));
                self.i += 4;
                Node::Bool(true)
            }
            b'f' => {
                assert!(self.b[self.i..].starts_with(b"false"));
                self.i += 5;
                Node::Bool(false)
            }
            b'n' => {
                assert!(self.b[self.i..].starts_with(b"null"));
                self.i += 4;
                Node::Null
            }
            _ => {
                let start = self.i;
                while self.i < self.b.len()
                    && matches!(self.b[self.i], b'0'..=b'9' | b'-' | b'+' | b'.' | b'e' | b'E')
                {
                    self.i += 1;
                }
                let lit = std::str::from_utf8(&self.b[start..self.i]).unwrap().to_string();
                let dval: f64 = lit.parse().unwrap();
                Node::Num(lit, dval)
            }
        }
    }
    fn string(&mut self) -> String {
        assert_eq!(self.b[self.i], b'"');
        self.i += 1;
        let mut out = String::new();
        loop {
            let c = self.b[self.i];
            self.i += 1;
            match c {
                b'"' => return out,
                b'\\' => {
                    let e = self.b[self.i];
                    self.i += 1;
                    match e {
                        b'n' => out.push('\n'),
                        b't' => out.push('\t'),
                        b'r' => out.push('\r'),
                        b'b' => out.push('\u{8}'),
                        b'f' => out.push('\u{c}'),
                        b'u' => {
                            let hex = std::str::from_utf8(&self.b[self.i..self.i + 4]).unwrap();
                            let code = u32::from_str_radix(hex, 16).unwrap();
                            self.i += 4;
                            out.push(char::from_u32(code).unwrap_or('?'));
                        }
                        other => out.push(other as char),
                    }
                }
                _ => out.push(c as char),
            }
        }
    }
}

fn fnv_step(h: u64, b: u8) -> u64 {
    (h ^ b as u64).wrapping_mul(1099511628211)
}

fn serialize(n: &Node, h: &mut u64) {
    let mut emit = |s: &str, h: &mut u64| {
        for &b in s.as_bytes() {
            *h = fnv_step(*h, b);
        }
    };
    match n {
        Node::Null => emit("null", h),
        Node::Bool(true) => emit("true", h),
        Node::Bool(false) => emit("false", h),
        Node::Num(lit, _) => emit(lit, h),
        Node::Str(s) => {
            emit("\"", h);
            for ch in s.chars() {
                if ch == '"' || ch == '\\' {
                    emit("\\", h);
                }
                let mut buf = [0u8; 4];
                emit(ch.encode_utf8(&mut buf), h);
            }
            emit("\"", h);
        }
        Node::Arr(items) => {
            emit("[", h);
            for (i, item) in items.iter().enumerate() {
                if i > 0 {
                    emit(",", h);
                }
                serialize(item, h);
            }
            emit("]", h);
        }
        Node::Obj(pairs) => {
            emit("{", h);
            for (i, (k, v)) in pairs.iter().enumerate() {
                if i > 0 {
                    emit(",", h);
                }
                emit("\"", h);
                emit(k, h);
                emit("\":", h);
                serialize(v, h);
            }
            emit("}", h);
        }
    }
}

fn obj_get<'a>(pairs: &'a [(String, Node)], key: &str) -> &'a Node {
    pairs.iter().find(|(k, _)| k == key).map(|(_, v)| v).unwrap()
}

fn main() {
    let path = std::env::args().nth(1).expect("usage: json <input>");
    let mut bytes = Vec::new();
    std::fs::File::open(path).unwrap().read_to_end(&mut bytes).unwrap();
    let input_fnv = bytes.iter().fold(14695981039346656037u64, |h, &b| fnv_step(h, b));

    let root = Parser { b: &bytes, i: 0 }.value();
    let items = match &root {
        Node::Arr(items) => items,
        _ => panic!("root not array"),
    };
    let mut sum_ids: i64 = 0;
    let mut sum_scores = 0.0f64;
    let mut name_chars: usize = 0;
    for rec in items {
        let pairs = match rec {
            Node::Obj(pairs) => pairs,
            _ => panic!("record not object"),
        };
        if let Node::Num(lit, _) = obj_get(pairs, "id") {
            sum_ids += lit.parse::<i64>().unwrap();
        }
        if let Node::Num(_, d) = obj_get(pairs, "score") {
            sum_scores += d;
        }
        if let Node::Str(s) = obj_get(pairs, "name") {
            name_chars += s.chars().count();
        }
    }
    let mut rt = 14695981039346656037u64;
    serialize(&root, &mut rt);
    println!("count {}", items.len());
    println!("sum_ids {}", sum_ids);
    println!("sum_scores {:.3}", sum_scores);
    println!("name_chars {}", name_chars);
    println!("roundtrip_fnv {:016x}", rt);
    println!("input_fnv {:016x}", input_fnv);
}
