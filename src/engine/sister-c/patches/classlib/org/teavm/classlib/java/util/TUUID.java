package org.teavm.classlib.java.util;

import java.io.Serializable;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.security.SecureRandom;

// THE SISTER'S java.util.UUID, in place of TeaVM 0.14.1's, which keeps the text it was given: it has no bits to ask for, no
// order, no nameUUIDFromBytes, takes any text for a UUID, and its random ones carry no version.
public final class TUUID implements Serializable, Comparable<TUUID> {
    private final long most;
    private final long least;

    public TUUID(long mostSigBits, long leastSigBits) {
        most = mostSigBits;
        least = leastSigBits;
    }

    private static TUUID of(byte[] b, int version) {
        b[6] = (byte) (b[6] & 0x0F | version << 4);
        b[8] = (byte) (b[8] & 0x3F | 0x80);
        long m = 0;
        long l = 0;
        for (int i = 0; i < 8; i++) {
            m = m << 8 | b[i] & 0xFF;
            l = l << 8 | b[i + 8] & 0xFF;
        }
        return new TUUID(m, l);
    }

    public static TUUID randomUUID() {
        byte[] b = new byte[16];
        new SecureRandom().nextBytes(b);
        return of(b, 4);
    }

    public static TUUID nameUUIDFromBytes(byte[] name) {
        try {
            return of(MessageDigest.getInstance("MD5").digest(name), 3);
        } catch (NoSuchAlgorithmException e) {
            throw new InternalError("MD5 not supported", e);
        }
    }

    public static TUUID fromString(String name) {
        String[] p = name.split("-", -1);
        if (name.length() > 36 || p.length != 5) {
            throw new IllegalArgumentException(name.length() > 36 ? "UUID string too large" : "Invalid UUID string: " + name);
        }
        long[] v = new long[5];
        for (int i = 0; i < 5; i++) {
            v[i] = Long.parseLong(p[i], 16);
        }
        return new TUUID((v[0] & 0xFFFFFFFFL) << 32 | (v[1] & 0xFFFF) << 16 | v[2] & 0xFFFF,
                (v[3] & 0xFFFF) << 48 | v[4] & 0xFFFFFFFFFFFFL);
    }

    public long getMostSignificantBits() {
        return most;
    }

    public long getLeastSignificantBits() {
        return least;
    }

    public int version() {
        return (int) (most >> 12 & 0xF);
    }

    public int variant() {
        return (int) (least >>> 64 - (least >>> 62) & least >> 63);
    }

    private static String hex(long v, int digits) {
        String s = Long.toHexString(v & (1L << digits * 4) - 1);
        return "0".repeat(digits - s.length()) + s;
    }

    @Override
    public String toString() {
        return hex(most >> 32, 8) + "-" + hex(most >> 16, 4) + "-" + hex(most, 4) + "-" + hex(least >> 48, 4) + "-" + hex(least, 12);
    }

    @Override
    public int hashCode() {
        long x = most ^ least;
        return (int) (x >> 32) ^ (int) x;
    }

    @Override
    public boolean equals(Object o) {
        return o instanceof TUUID && ((TUUID) o).most == most && ((TUUID) o).least == least;
    }

    @Override
    public int compareTo(TUUID o) {
        int c = Long.compare(most, o.most);
        return c != 0 ? c : Long.compare(least, o.least);
    }
}
