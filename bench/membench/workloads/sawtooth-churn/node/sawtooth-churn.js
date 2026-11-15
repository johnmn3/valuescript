// sawtooth-churn — Lane C Track 3 port. Variant: rules-faithful
// (to the parameter card in ../README.md, also published in the lane
// STATUS 2026-10-25).
//
// One shared xorshift32 stream; draw order per object: size, payload,
// keep (k mod 16 < 3). JS bitwise ops work on the same 32 bits; the
// state is normalized with >>> 0 so mod arithmetic reads the unsigned
// value exactly (all values < 2^32 are exact doubles). The checksum
// multiply uses Math.imul, the exact 32-bit multiply. Kept objects
// are plain Arrays in a plain Array; the previous round's retained
// structure is dropped whole (unreferenced) each round.

let rngState = 0x9e3779b9;

function nextU32() {
  rngState ^= rngState << 13;
  rngState ^= rngState >>> 17;
  rngState ^= rngState << 5;
  rngState = rngState >>> 0;
  return rngState;
}

function main() {
  const rounds = process.argv.length > 2 ? parseInt(process.argv[2], 10) : 24;
  const burst = process.argv.length > 3 ? parseInt(process.argv[3], 10) : 200000;

  let prev = null;

  for (let r = 0; r < rounds; r++) {
    const retained = [];
    let totalWords = 0;
    for (let i = 0; i < burst; i++) {
      const u = nextU32();
      const c = u % 100;
      let words;
      if (c < 70) words = 2 + ((u >>> 8) % 3);
      else if (c < 95) words = 8 + ((u >>> 8) % 24);
      else words = 64 + ((u >>> 8) % 64);
      const payload = new Array(words);
      for (let j = 0; j < words; j++) payload[j] = nextU32();
      const k = nextU32();
      if ((k & 15) < 3) { // k mod 16 < 3
        retained.push(payload);
        totalWords += words;
      }
    }
    let h = 2166136261 | 0; // 0x811C9DC5 as raw bits
    for (const obj of retained) {
      for (const w of obj) {
        h = Math.imul(h ^ w, 16777619);
      }
    }
    process.stdout.write(
      `round ${r} retained ${retained.length} words ${totalWords} checksum ${(h >>> 0).toString(16).padStart(8, "0")}\n`);
    prev = retained; // previous round's structure drops here, whole
  }
  process.stdout.write(`done rounds=${rounds} objects=${rounds * burst}\n`);
}

main();
