package org.teavm.classlib.java.util;

import java.io.Serializable;
import java.security.SecureRandom;

/**
 * Full java.util.UUID shadow for the spike classlib: TeaVM 0.14.1's TUUID
 * has no (long,long) constructor and no significant-bits accessors, which
 * Clojure's test suite needs (clojure.data.generators/uuid and
 * clojure.test.check.generators both call (UUID. msb lsb); measured
 * 2026-11-10, c0-conformance chunk-02 build: "Method
 * java.util.UUID.<init>(JJ)V was not found", 2 severe problems).
 * Value semantics follow the JDK: version/variant/timestamp field layout,
 * canonical 8-4-4-4-12 toString, strict fromString.
 */
public class TUUID implements Serializable, Comparable<TUUID> {
    private static final long serialVersionUID = -4856846361193249489L;

    private final long mostSigBits;
    private final long leastSigBits;

    private static class Holder {
        static final SecureRandom numberGenerator = new SecureRandom();
    }

    public TUUID(long mostSigBits, long leastSigBits) {
        this.mostSigBits = mostSigBits;
        this.leastSigBits = leastSigBits;
    }

    public static TUUID randomUUID() {
        byte[] randomBytes = new byte[16];
        Holder.numberGenerator.nextBytes(randomBytes);
        randomBytes[6] &= 0x0f;  /* clear version     */
        randomBytes[6] |= 0x40;  /* set to version 4  */
        randomBytes[8] &= 0x3f;  /* clear variant     */
        randomBytes[8] |= 0x80;  /* set to IETF variant */
        long msb = 0;
        long lsb = 0;
        for (int i = 0; i < 8; i++) {
            msb = (msb << 8) | (randomBytes[i] & 0xff);
        }
        for (int i = 8; i < 16; i++) {
            lsb = (lsb << 8) | (randomBytes[i] & 0xff);
        }
        return new TUUID(msb, lsb);
    }

    public static TUUID fromString(String name) {
        String[] components = name.split("-");
        if (components.length != 5) {
            throw new IllegalArgumentException("Invalid UUID string: " + name);
        }
        for (int i = 0; i < 5; i++) {
            components[i] = "0x" + components[i];
        }
        long mostSigBits = Long.decode(components[0]).longValue();
        mostSigBits <<= 16;
        mostSigBits |= Long.decode(components[1]).longValue();
        mostSigBits <<= 16;
        mostSigBits |= Long.decode(components[2]).longValue();
        long leastSigBits = Long.decode(components[3]).longValue();
        leastSigBits <<= 48;
        leastSigBits |= Long.decode(components[4]).longValue();
        return new TUUID(mostSigBits, leastSigBits);
    }

    public static TUUID nameUUIDFromBytes(byte[] name) {
        // MD5-based version 3, matching the JDK. MessageDigest is provided
        // by the classlib; if it is absent this throws, like the JDK does
        // when MD5 is unavailable (IllegalStateException there).
        java.security.MessageDigest md;
        try {
            md = java.security.MessageDigest.getInstance("MD5");
        } catch (java.security.NoSuchAlgorithmException e) {
            throw new InternalError("MD5 not supported", e);
        }
        byte[] md5Bytes = md.digest(name);
        md5Bytes[6] &= 0x0f;  /* clear version        */
        md5Bytes[6] |= 0x30;  /* set to version 3     */
        md5Bytes[8] &= 0x3f;  /* clear variant        */
        md5Bytes[8] |= 0x80;  /* set to IETF variant  */
        long msb = 0;
        long lsb = 0;
        for (int i = 0; i < 8; i++) {
            msb = (msb << 8) | (md5Bytes[i] & 0xff);
        }
        for (int i = 8; i < 16; i++) {
            lsb = (lsb << 8) | (md5Bytes[i] & 0xff);
        }
        return new TUUID(msb, lsb);
    }

    public long getLeastSignificantBits() {
        return leastSigBits;
    }

    public long getMostSignificantBits() {
        return mostSigBits;
    }

    public int version() {
        return (int) ((mostSigBits >> 12) & 0x0f);
    }

    public int variant() {
        if (((leastSigBits >>> 63) & 1) == 0) {
            return 0;
        } else if (((leastSigBits >>> 62) & 1) == 0) {
            return 2;
        } else if (((leastSigBits >>> 61) & 1) == 0) {
            return 6;
        } else {
            return 7;
        }
    }

    public long timestamp() {
        if (version() != 1) {
            throw new UnsupportedOperationException("Not a time-based UUID");
        }
        return (mostSigBits & 0x0FFFL) << 48
                | ((mostSigBits >> 16) & 0x0FFFFL) << 32
                | mostSigBits >>> 32;
    }

    public int clockSequence() {
        if (version() != 1) {
            throw new UnsupportedOperationException("Not a time-based UUID");
        }
        return (int) ((leastSigBits & 0x3FFF000000000000L) >>> 48);
    }

    public long node() {
        if (version() != 1) {
            throw new UnsupportedOperationException("Not a time-based UUID");
        }
        return leastSigBits & 0x0000FFFFFFFFFFFFL;
    }

    @Override
    public String toString() {
        return digits(mostSigBits >> 32, 8) + "-"
                + digits(mostSigBits >> 16, 4) + "-"
                + digits(mostSigBits, 4) + "-"
                + digits(leastSigBits >> 48, 4) + "-"
                + digits(leastSigBits, 12);
    }

    private static String digits(long val, int digits) {
        long hi = 1L << (digits * 4);
        return Long.toHexString(hi | (val & (hi - 1))).substring(1);
    }

    @Override
    public int hashCode() {
        long hilo = mostSigBits ^ leastSigBits;
        return ((int) (hilo >> 32)) ^ (int) hilo;
    }

    @Override
    public boolean equals(Object obj) {
        if (obj == null || obj.getClass() != getClass()) {
            return false;
        }
        TUUID id = (TUUID) obj;
        return mostSigBits == id.mostSigBits && leastSigBits == id.leastSigBits;
    }

    @Override
    public int compareTo(TUUID val) {
        if (mostSigBits < val.mostSigBits) {
            return -1;
        } else if (mostSigBits > val.mostSigBits) {
            return 1;
        } else if (leastSigBits < val.leastSigBits) {
            return -1;
        } else if (leastSigBits > val.leastSigBits) {
            return 1;
        } else {
            return 0;
        }
    }
}
