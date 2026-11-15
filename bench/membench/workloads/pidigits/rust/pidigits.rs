// pidigits — Benchmarks Game task, from the published spec.
// Lane C Track 1 port. Variant: rules-faithful. Exact digits.
// Row algorithm: Machin in scaled integer arithmetic (see
// ../c/pidigits.c). Rust std has no bignum, so this carries the
// same minimal base-10^9 bignum as the C port.

const BASE: u64 = 1_000_000_000;

#[derive(Clone)]
struct Big {
    limb: Vec<u32>, // little-endian, trimmed
}

impl Big {
    fn zero() -> Big {
        Big { limb: Vec::new() }
    }
    fn small(v: u32) -> Big {
        if v == 0 {
            Big::zero()
        } else {
            Big { limb: vec![v] }
        }
    }
    fn is_zero(&self) -> bool {
        self.limb.is_empty()
    }
    fn trim(&mut self) {
        while self.limb.last() == Some(&0) {
            self.limb.pop();
        }
    }
    fn mul_small(&mut self, m: u32) {
        if m == 0 {
            self.limb.clear();
            return;
        }
        let mut carry: u64 = 0;
        for l in self.limb.iter_mut() {
            let cur = *l as u64 * m as u64 + carry;
            *l = (cur % BASE) as u32;
            carry = cur / BASE;
        }
        if carry > 0 {
            self.limb.push(carry as u32);
        }
    }
    fn div_small(&mut self, d: u32) {
        let mut rem: u64 = 0;
        for i in (0..self.limb.len()).rev() {
            let cur = rem * BASE + self.limb[i] as u64;
            self.limb[i] = (cur / d as u64) as u32;
            rem = cur % d as u64;
        }
        self.trim();
    }
    fn add(&mut self, a: &Big) {
        let n = self.limb.len().max(a.limb.len());
        self.limb.resize(n, 0);
        let mut carry: u64 = 0;
        for i in 0..n {
            let cur = carry + self.limb[i] as u64 + *a.limb.get(i).unwrap_or(&0) as u64;
            self.limb[i] = (cur % BASE) as u32;
            carry = cur / BASE;
        }
        if carry > 0 {
            self.limb.push(carry as u32);
        }
    }
    fn sub(&mut self, a: &Big) {
        // requires self >= a
        let mut borrow: i64 = 0;
        for i in 0..self.limb.len() {
            let cur = self.limb[i] as i64 - borrow - *a.limb.get(i).unwrap_or(&0) as i64;
            if cur < 0 {
                self.limb[i] = (cur + BASE as i64) as u32;
                borrow = 1;
            } else {
                self.limb[i] = cur as u32;
                borrow = 0;
            }
        }
        self.trim();
    }
}

fn arctan_inv(scale: &Big, x: u32) -> Big {
    let mut term = scale.clone();
    term.div_small(x);
    let mut sum = Big::zero();
    let x2 = x * x;
    let mut k = 1u32;
    let mut negate = false;
    while !term.is_zero() {
        let mut add = term.clone();
        add.div_small(k);
        if negate {
            sum.sub(&add);
        } else {
            sum.add(&add);
        }
        term.div_small(x2);
        k += 2;
        negate = !negate;
    }
    sum
}

fn main() {
    let digits: usize = std::env::args()
        .nth(1)
        .and_then(|a| a.parse().ok())
        .unwrap_or(1000);
    let guard = 15usize;
    let total = digits + guard;

    let mut scale = Big::small(1);
    for _ in 0..total - 1 {
        scale.mul_small(10);
    }

    let mut a5 = arctan_inv(&scale, 5);
    a5.mul_small(16);
    let mut a239 = arctan_inv(&scale, 239);
    a239.mul_small(4);
    let mut pi = a5;
    pi.sub(&a239);
    for _ in 0..guard {
        pi.div_small(10);
    }

    // Decimal digits, peeled from the least significant end.
    let mut chars = vec![b'0'; digits];
    let mut tmp = pi;
    for i in (0..digits).rev() {
        let mut q = tmp.clone();
        q.div_small(10);
        let mut back = q.clone();
        back.mul_small(10);
        let mut rem = tmp.clone();
        rem.sub(&back);
        chars[i] = b'0' + (if rem.is_zero() { 0 } else { rem.limb[0] as u8 });
        tmp = q;
    }
    let s = String::from_utf8(chars).unwrap();

    let mut i = 0;
    while i < digits {
        let take = (digits - i).min(10);
        println!("{:width$}\t:{}", &s[i..i + take], i + take, width = 10);
        i += 10;
    }
}
