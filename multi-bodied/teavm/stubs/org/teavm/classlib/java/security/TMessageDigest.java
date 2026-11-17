package org.teavm.classlib.java.security;

// spike stub: the fork classlib has no java.security at all, but
// portable Eve source (eve.flat.chunk's layout fingerprint, chunk.cljc:434)
// calls MessageDigest.getInstance("SHA-256") + digest(byte[]) directly.
// A real SHA-256 (FIPS 180-4) over int arithmetic — TeaVM-safe, no
// provider/SPI machinery. Algorithms other than SHA-256 refuse by
// name through NoSuchAlgorithmException, per the JDK contract.
public class TMessageDigest {
    private static final int[] K = {
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    };

    private final String algorithm;
    private final int[] state = new int[8];
    private final byte[] block = new byte[64];
    private int blockLen;
    private long totalLen;

    protected TMessageDigest(String algorithm) {
        this.algorithm = algorithm;
        engineReset();
    }

    public static TMessageDigest getInstance(String algorithm) throws TNoSuchAlgorithmException {
        if ("SHA-256".equals(algorithm) || "SHA256".equals(algorithm)) {
            return new TMessageDigest("SHA-256");
        }
        throw new TNoSuchAlgorithmException(
                algorithm + ": MessageDigest not available in a TeaVM body (SHA-256 only)");
    }

    public final String getAlgorithm() {
        return algorithm;
    }

    public final int getDigestLength() {
        return 32;
    }

    public final void update(byte input) {
        totalLen += 1;
        feedByte(input);
    }

    public final void update(byte[] input) {
        update(input, 0, input.length);
    }

    public final void update(byte[] input, int offset, int len) {
        totalLen += len;
        feed(input, offset, len);
    }

    public final byte[] digest() {
        long bitLen = totalLen * 8L;
        feedByte((byte) 0x80);
        while (blockLen != 56) {
            feedByte((byte) 0);
        }
        for (int i = 7; i >= 0; i--) {
            feedByte((byte) (bitLen >>> (8 * i)));
        }
        byte[] out = new byte[32];
        for (int i = 0; i < 8; i++) {
            out[4 * i] = (byte) (state[i] >>> 24);
            out[4 * i + 1] = (byte) (state[i] >>> 16);
            out[4 * i + 2] = (byte) (state[i] >>> 8);
            out[4 * i + 3] = (byte) state[i];
        }
        engineReset();
        return out;
    }

    public final byte[] digest(byte[] input) {
        update(input);
        return digest();
    }

    public final void reset() {
        engineReset();
    }

    private void engineReset() {
        state[0] = 0x6a09e667; state[1] = 0xbb67ae85; state[2] = 0x3c6ef372; state[3] = 0xa54ff53a;
        state[4] = 0x510e527f; state[5] = 0x9b05688c; state[6] = 0x1f83d9ab; state[7] = 0x5be0cd19;
        blockLen = 0;
        totalLen = 0;
    }

    private void feedByte(byte b) {
        block[blockLen++] = b;
        if (blockLen == 64) {
            processBlock(block, 0);
            blockLen = 0;
        }
    }

    private void feed(byte[] input, int offset, int len) {
        while (len > 0) {
            int n = Math.min(len, 64 - blockLen);
            System.arraycopy(input, offset, block, blockLen, n);
            blockLen += n;
            offset += n;
            len -= n;
            if (blockLen == 64) {
                processBlock(block, 0);
                blockLen = 0;
            }
        }
    }

    private void processBlock(byte[] b, int off) {
        int[] w = new int[64];
        for (int i = 0; i < 16; i++) {
            w[i] = ((b[off + 4 * i] & 0xFF) << 24)
                    | ((b[off + 4 * i + 1] & 0xFF) << 16)
                    | ((b[off + 4 * i + 2] & 0xFF) << 8)
                    | (b[off + 4 * i + 3] & 0xFF);
        }
        for (int i = 16; i < 64; i++) {
            int s0 = Integer.rotateRight(w[i - 15], 7) ^ Integer.rotateRight(w[i - 15], 18) ^ (w[i - 15] >>> 3);
            int s1 = Integer.rotateRight(w[i - 2], 17) ^ Integer.rotateRight(w[i - 2], 19) ^ (w[i - 2] >>> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        int a = state[0], bb = state[1], c = state[2], d = state[3];
        int e = state[4], f = state[5], g = state[6], h = state[7];
        for (int i = 0; i < 64; i++) {
            int s1 = Integer.rotateRight(e, 6) ^ Integer.rotateRight(e, 11) ^ Integer.rotateRight(e, 25);
            int ch = (e & f) ^ (~e & g);
            int t1 = h + s1 + ch + K[i] + w[i];
            int s0 = Integer.rotateRight(a, 2) ^ Integer.rotateRight(a, 13) ^ Integer.rotateRight(a, 22);
            int maj = (a & bb) ^ (a & c) ^ (bb & c);
            int t2 = s0 + maj;
            h = g; g = f; f = e; e = d + t1;
            d = c; c = bb; bb = a; a = t1 + t2;
        }
        state[0] += a; state[1] += bb; state[2] += c; state[3] += d;
        state[4] += e; state[5] += f; state[6] += g; state[7] += h;
    }
}
