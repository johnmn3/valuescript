package org.teavm.classlib.java.security;

// no-java-newprog (compiled-hosts, docs/bazel-lanes/no-java-newprog/DESIGN.md): TeaVM 0.14.1's classlib has no
// java.security.MessageDigest. ModC's translator asks for two algorithms: SHA-256, which Endive's Parser digests
// every module with (Parser.java:110-111, :289; the default of run.endive.wasm.Parser.DIGEST_ALGORITHM), and SHA-1,
// which ModC names a long label by (ModC.java:460, hex16). The JDK contract for those two (FIPS 180-4), byte for
// byte; any other name is NoSuchAlgorithmException, as on a JDK without that provider. Not a stand-in: ModC's C
// must equal the JVM ModC's, which the gate checks.
public class TMessageDigest {
    private static final int[] K256 = {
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
    private final boolean sha256;
    private final int[] h;
    private final int[] w;
    private final byte[] block = new byte[64];
    private int fill;
    private long length;

    protected TMessageDigest(String algorithm) {
        this.algorithm = algorithm;
        this.sha256 = "SHA-256".equals(algorithm);
        this.h = new int[sha256 ? 8 : 5];
        this.w = new int[sha256 ? 64 : 80];
        reset();
    }

    public static TMessageDigest getInstance(String algorithm) throws TNoSuchAlgorithmException {
        if ("SHA-1".equals(algorithm) || "SHA1".equals(algorithm) || "SHA".equals(algorithm)) {
            return new TMessageDigest("SHA-1");
        }
        if ("SHA-256".equals(algorithm) || "SHA256".equals(algorithm)) {
            return new TMessageDigest("SHA-256");
        }
        throw new TNoSuchAlgorithmException(algorithm + " MessageDigest not available");
    }

    public final String getAlgorithm() {
        return algorithm;
    }

    public final int getDigestLength() {
        return sha256 ? 32 : 20;
    }

    public void reset() {
        if (sha256) {
            h[0] = 0x6a09e667; h[1] = 0xbb67ae85; h[2] = 0x3c6ef372; h[3] = 0xa54ff53a;
            h[4] = 0x510e527f; h[5] = 0x9b05688c; h[6] = 0x1f83d9ab; h[7] = 0x5be0cd19;
        } else {
            h[0] = 0x67452301; h[1] = 0xEFCDAB89; h[2] = 0x98BADCFE; h[3] = 0x10325476; h[4] = 0xC3D2E1F0;
        }
        fill = 0;
        length = 0;
    }

    public void update(byte b) {
        block[fill++] = b;
        length++;
        if (fill == 64) {
            compress();
            fill = 0;
        }
    }

    public void update(byte[] b, int off, int len) {
        for (int i = 0; i < len; i++) {
            update(b[off + i]);
        }
    }

    public void update(byte[] b) {
        update(b, 0, b.length);
    }

    public byte[] digest(byte[] b) {
        update(b);
        return digest();
    }

    public byte[] digest() {
        long bits = length * 8;
        update((byte) 0x80);
        while (fill != 56) {
            update((byte) 0);
        }
        for (int i = 7; i >= 0; i--) {
            update((byte) (bits >>> (i * 8)));
        }
        byte[] out = new byte[h.length * 4];
        for (int i = 0; i < h.length; i++) {
            out[i * 4] = (byte) (h[i] >>> 24);
            out[i * 4 + 1] = (byte) (h[i] >>> 16);
            out[i * 4 + 2] = (byte) (h[i] >>> 8);
            out[i * 4 + 3] = (byte) h[i];
        }
        reset();
        return out;
    }

    private void compress() {
        for (int i = 0; i < 16; i++) {
            w[i] = ((block[i * 4] & 0xff) << 24) | ((block[i * 4 + 1] & 0xff) << 16)
                    | ((block[i * 4 + 2] & 0xff) << 8) | (block[i * 4 + 3] & 0xff);
        }
        if (sha256) {
            compress256();
        } else {
            compress1();
        }
    }

    private void compress1() {
        for (int i = 16; i < 80; i++) {
            w[i] = Integer.rotateLeft(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
        }
        int a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
        for (int i = 0; i < 80; i++) {
            int f, k;
            if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
            else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
            else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
            else { f = b ^ c ^ d; k = 0xCA62C1D6; }
            int t = Integer.rotateLeft(a, 5) + f + e + k + w[i];
            e = d; d = c; c = Integer.rotateLeft(b, 30); b = a; a = t;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
    }

    private void compress256() {
        for (int i = 16; i < 64; i++) {
            int s0 = Integer.rotateRight(w[i - 15], 7) ^ Integer.rotateRight(w[i - 15], 18) ^ (w[i - 15] >>> 3);
            int s1 = Integer.rotateRight(w[i - 2], 17) ^ Integer.rotateRight(w[i - 2], 19) ^ (w[i - 2] >>> 10);
            w[i] = w[i - 16] + s0 + w[i - 7] + s1;
        }
        int a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7];
        for (int i = 0; i < 64; i++) {
            int s1 = Integer.rotateRight(e, 6) ^ Integer.rotateRight(e, 11) ^ Integer.rotateRight(e, 25);
            int ch = (e & f) ^ (~e & g);
            int t1 = hh + s1 + ch + K256[i] + w[i];
            int s0 = Integer.rotateRight(a, 2) ^ Integer.rotateRight(a, 13) ^ Integer.rotateRight(a, 22);
            int maj = (a & b) ^ (a & c) ^ (b & c);
            int t2 = s0 + maj;
            hh = g; g = f; f = e; e = d + t1; d = c; c = b; b = a; a = t1 + t2;
        }
        h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e; h[5] += f; h[6] += g; h[7] += hh;
    }
}
