package org.teavm.classlib.java.security;

import java.util.Arrays;

/**
 * Track B patch: java.security.MessageDigest for TeaVM's classlib, which has none. SHA-256 only (FIPS 180-4), the one
 * algorithm endive uses (its module digest in run.endive.wasm.Parser and the compiler's function-cache keys). Any other
 * name throws NoSuchAlgorithmException, as the JDK does for an unknown algorithm. Same results as the JDK's SHA-256,
 * checked on the JVM against it by ejt.nojdk.Sha256Check.
 */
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
    private final int[] h = new int[8];
    private final int[] w = new int[64];
    private final byte[] block = new byte[64];
    private int blockLen;
    private long total;

    protected TMessageDigest(String algorithm) {
        this.algorithm = algorithm;
        reset();
    }

    public static TMessageDigest getInstance(String algorithm) throws TNoSuchAlgorithmException {
        if (algorithm != null && (algorithm.equalsIgnoreCase("SHA-256") || algorithm.equalsIgnoreCase("SHA256"))) {
            return new TMessageDigest("SHA-256");
        }
        throw new TNoSuchAlgorithmException(algorithm + " MessageDigest not available");
    }

    public final String getAlgorithm() {
        return algorithm;
    }

    public final int getDigestLength() {
        return 32;
    }

    public void reset() {
        h[0] = 0x6a09e667;
        h[1] = 0xbb67ae85;
        h[2] = 0x3c6ef372;
        h[3] = 0xa54ff53a;
        h[4] = 0x510e527f;
        h[5] = 0x9b05688c;
        h[6] = 0x1f83d9ab;
        h[7] = 0x5be0cd19;
        blockLen = 0;
        total = 0;
    }

    public void update(byte input) {
        block[blockLen++] = input;
        total++;
        if (blockLen == 64) {
            compress(block, 0);
            blockLen = 0;
        }
    }

    public void update(byte[] input) {
        update(input, 0, input.length);
    }

    public void update(byte[] input, int offset, int len) {
        if (input == null) {
            throw new IllegalArgumentException("No input buffer given");
        }
        if (offset < 0 || len < 0 || offset > input.length - len) {
            throw new IllegalArgumentException("Bad arguments");
        }
        total += len;
        if (blockLen > 0) {
            int n = Math.min(64 - blockLen, len);
            System.arraycopy(input, offset, block, blockLen, n);
            blockLen += n;
            offset += n;
            len -= n;
            if (blockLen < 64) {
                return;
            }
            compress(block, 0);
            blockLen = 0;
        }
        while (len >= 64) {
            compress(input, offset);
            offset += 64;
            len -= 64;
        }
        System.arraycopy(input, offset, block, 0, len);
        blockLen = len;
    }

    public byte[] digest() {
        long bits = total * 8;
        byte[] pad = new byte[(blockLen < 56 ? 56 : 120) - blockLen + 8];
        pad[0] = (byte) 0x80;
        for (int i = 0; i < 8; i++) {
            pad[pad.length - 1 - i] = (byte) (bits >>> (8 * i));
        }
        update(pad, 0, pad.length);
        byte[] out = new byte[32];
        for (int i = 0; i < 8; i++) {
            out[4 * i] = (byte) (h[i] >>> 24);
            out[4 * i + 1] = (byte) (h[i] >>> 16);
            out[4 * i + 2] = (byte) (h[i] >>> 8);
            out[4 * i + 3] = (byte) h[i];
        }
        reset();
        return out;
    }

    public byte[] digest(byte[] input) {
        update(input);
        return digest();
    }

    public static boolean isEqual(byte[] a, byte[] b) {
        return Arrays.equals(a, b);
    }

    private void compress(byte[] b, int off) {
        for (int t = 0; t < 16; t++) {
            int p = off + 4 * t;
            w[t] = (b[p] << 24) | ((b[p + 1] & 0xff) << 16) | ((b[p + 2] & 0xff) << 8) | (b[p + 3] & 0xff);
        }
        for (int t = 16; t < 64; t++) {
            int x = w[t - 15];
            int y = w[t - 2];
            int s0 = Integer.rotateRight(x, 7) ^ Integer.rotateRight(x, 18) ^ (x >>> 3);
            int s1 = Integer.rotateRight(y, 17) ^ Integer.rotateRight(y, 19) ^ (y >>> 10);
            w[t] = w[t - 16] + s0 + w[t - 7] + s1;
        }
        int a = h[0];
        int bb = h[1];
        int c = h[2];
        int d = h[3];
        int e = h[4];
        int f = h[5];
        int g = h[6];
        int hh = h[7];
        for (int t = 0; t < 64; t++) {
            int s1 = Integer.rotateRight(e, 6) ^ Integer.rotateRight(e, 11) ^ Integer.rotateRight(e, 25);
            int ch = (e & f) ^ (~e & g);
            int t1 = hh + s1 + ch + K[t] + w[t];
            int s0 = Integer.rotateRight(a, 2) ^ Integer.rotateRight(a, 13) ^ Integer.rotateRight(a, 22);
            int maj = (a & bb) ^ (a & c) ^ (bb & c);
            int t2 = s0 + maj;
            hh = g;
            g = f;
            f = e;
            e = d + t1;
            d = c;
            c = bb;
            bb = a;
            a = t1 + t2;
        }
        h[0] += a;
        h[1] += bb;
        h[2] += c;
        h[3] += d;
        h[4] += e;
        h[5] += f;
        h[6] += g;
        h[7] += hh;
    }
}
