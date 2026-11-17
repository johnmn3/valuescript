/** In-module AES-256 (FIPS-197) and AES-256-CTR (SP 800-38A: the whole
 *  16-byte counter incremented big-endian, F.5). TeaVM's classlib has
 *  no Cipher. The S-box is computed (GF(2^8) inverse + the affine
 *  transform), never transcribed, so there is no table to mistype;
 *  Aes256Vectors pins the FIPS-197 C.3 and F.5.5 outputs. */
public final class Aes256 {
    private Aes256() {}

    private static final int[] SBOX = buildSbox();

    private static int[] buildSbox() {
        // exp/log over GF(2^8) with generator 3, modulus x^8+x^4+x^3+x+1
        int[] exp = new int[512];
        int[] log = new int[256];
        int x = 1;
        for (int i = 0; i < 255; i++) {
            exp[i] = x;
            log[x] = i;
            x = mulRaw(x, 3);
        }
        for (int i = 255; i < 512; i++) exp[i] = exp[i - 255];
        int[] s = new int[256];
        for (int i = 0; i < 256; i++) {
            int inv = (i == 0) ? 0 : exp[255 - log[i]];
            s[i] = (inv ^ rotl8(inv, 1) ^ rotl8(inv, 2) ^ rotl8(inv, 3) ^ rotl8(inv, 4) ^ 0x63) & 0xff;
        }
        return s;
    }

    private static int rotl8(int v, int n) {
        return ((v << n) | (v >>> (8 - n))) & 0xff;
    }

    /** GF(2^8) product, Russian-peasant over the field polynomial. */
    private static int mulRaw(int a, int b) {
        int p = 0;
        for (int i = 0; i < 8; i++) {
            if ((b & 1) != 0) p ^= a;
            boolean hi = (a & 0x80) != 0;
            a = (a << 1) & 0xff;
            if (hi) a ^= 0x1b;
            b >>>= 1;
        }
        return p;
    }

    private static int xtime(int v) {
        return ((v << 1) & 0xff) ^ (((v & 0x80) != 0) ? 0x1b : 0);
    }

    /** The 60 round-key words of a 32-byte key (Nk 8, Nr 14). */
    private static int[] expandKey(byte[] key) {
        int[] w = new int[60];
        for (int i = 0; i < 8; i++) {
            w[i] = ((key[4 * i] & 0xff) << 24) | ((key[4 * i + 1] & 0xff) << 16)
                    | ((key[4 * i + 2] & 0xff) << 8) | (key[4 * i + 3] & 0xff);
        }
        int rcon = 1;
        for (int i = 8; i < 60; i++) {
            int t = w[i - 1];
            if (i % 8 == 0) {
                t = subWord(rotWord(t)) ^ (rcon << 24);
                rcon = xtime(rcon);
            } else if (i % 8 == 4) {
                t = subWord(t);
            }
            w[i] = w[i - 8] ^ t;
        }
        return w;
    }

    private static int rotWord(int v) {
        return (v << 8) | (v >>> 24);
    }

    private static int subWord(int v) {
        return (SBOX[(v >>> 24) & 0xff] << 24) | (SBOX[(v >>> 16) & 0xff] << 16)
                | (SBOX[(v >>> 8) & 0xff] << 8) | SBOX[v & 0xff];
    }

    /** One 16-byte block under a 32-byte key. */
    public static byte[] encryptBlock(byte[] key, byte[] block) {
        int[] w = expandKey(key);
        int[] s = new int[16];
        for (int i = 0; i < 16; i++) s[i] = block[i] & 0xff;
        addRoundKey(s, w, 0);
        for (int round = 1; round < 14; round++) {
            subBytes(s);
            shiftRows(s);
            mixColumns(s);
            addRoundKey(s, w, round);
        }
        subBytes(s);
        shiftRows(s);
        addRoundKey(s, w, 14);
        byte[] out = new byte[16];
        for (int i = 0; i < 16; i++) out[i] = (byte) s[i];
        return out;
    }

    /** data XOR the keystream: counter starts at iv, incremented
     *  big-endian over all 16 bytes per block (F.5.5's mode). */
    public static byte[] ctr(byte[] key, byte[] iv, byte[] data) {
        byte[] counter = new byte[16];
        System.arraycopy(iv, 0, counter, 0, 16);
        byte[] out = new byte[data.length];
        for (int off = 0; off < data.length; off += 16) {
            byte[] ks = encryptBlock(key, counter);
            int n = Math.min(16, data.length - off);
            for (int i = 0; i < n; i++) out[off + i] = (byte) (data[off + i] ^ ks[i]);
            for (int i = 15; i >= 0; i--) {
                counter[i] = (byte) ((counter[i] & 0xff) + 1);
                if ((counter[i] & 0xff) != 0) break;
            }
        }
        return out;
    }

    private static void addRoundKey(int[] s, int[] w, int round) {
        for (int c = 0; c < 4; c++) {
            int word = w[round * 4 + c];
            s[4 * c] ^= (word >>> 24) & 0xff;
            s[4 * c + 1] ^= (word >>> 16) & 0xff;
            s[4 * c + 2] ^= (word >>> 8) & 0xff;
            s[4 * c + 3] ^= word & 0xff;
        }
    }

    private static void subBytes(int[] s) {
        for (int i = 0; i < 16; i++) s[i] = SBOX[s[i]];
    }

    private static void shiftRows(int[] s) {
        int[] t = new int[16];
        for (int r = 0; r < 4; r++) {
            for (int c = 0; c < 4; c++) {
                t[r + 4 * c] = s[r + 4 * ((c + r) % 4)];
            }
        }
        System.arraycopy(t, 0, s, 0, 16);
    }

    private static void mixColumns(int[] s) {
        for (int c = 0; c < 4; c++) {
            int a0 = s[4 * c], a1 = s[4 * c + 1], a2 = s[4 * c + 2], a3 = s[4 * c + 3];
            s[4 * c] = xtime(a0) ^ (xtime(a1) ^ a1) ^ a2 ^ a3;
            s[4 * c + 1] = a0 ^ xtime(a1) ^ (xtime(a2) ^ a2) ^ a3;
            s[4 * c + 2] = a0 ^ a1 ^ xtime(a2) ^ (xtime(a3) ^ a3);
            s[4 * c + 3] = (xtime(a0) ^ a0) ^ a1 ^ a2 ^ xtime(a3);
        }
    }
}
