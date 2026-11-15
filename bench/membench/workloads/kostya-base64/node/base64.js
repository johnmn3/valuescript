// kostya-base64 — Track 2 port of vs/bench/kostya/base64.js (the
// kostya/benchmarks base64 workload; see ../ATTRIBUTION.md and
// ../README.md). Variant: rules-faithful to the original's
// computation; the TCP timing harness is stripped and the input
// is the lane's xorshift32 stream instead of all-'a' bytes (see
// README). The codec itself is Node's Buffer base64, exactly as
// in the original entry.

function xorshiftBytes(size) {
  const buf = Buffer.alloc(size);
  let s = 0x9e3779b9;
  for (let i = 0; i < size; i++) {
    s ^= (s << 13) | 0; s >>>= 0;
    s ^= s >>> 17;
    s ^= (s << 5) | 0; s >>>= 0;
    buf[i] = s & 0xff;
  }
  return buf;
}

function fnv1a(buf) {
  let h = 0xcbf29ce484222325n;
  const prime = 0x100000001b3n;
  const mask = 0xffffffffffffffffn;
  for (let i = 0; i < buf.length; i++) {
    h ^= BigInt(buf[i]);
    h = (h * prime) & mask;
  }
  return h.toString(16).padStart(16, "0");
}

function main() {
  const size = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 131072;
  const reps = process.argv.length > 3 ? parseInt(process.argv[3], 10) : 8192;
  const buf = xorshiftBytes(size);

  let sEncoded = 0, sDecoded = 0;
  let enc = "", dec = null;
  for (let r = 0; r < reps; r++) {
    enc = buf.toString("base64");
    sEncoded += enc.length;
    dec = Buffer.from(enc, "base64");
    sDecoded += dec.length;
  }

  const encBytes = Buffer.from(enc, "latin1");
  console.log(`sums ${sEncoded} ${sDecoded}`);
  console.log(`encoded ${enc.length} ${fnv1a(encBytes)}`);
  console.log(`decoded ${dec.length} ${fnv1a(dec)}`);
  console.log(`input ${fnv1a(buf)}`);
  console.log(`head ${enc.slice(0, 64)}`);
  console.log(`tail ${enc.slice(-16)}`);
}

main();
