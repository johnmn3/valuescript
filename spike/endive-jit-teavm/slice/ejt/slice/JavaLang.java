package ejt.slice;

import java.util.Set;

/**
 * The pure java.lang statics the slice lowers straight to wasm instructions (endive's OpcodeImpl helpers call them).
 * Each has a JDK-specified result that a wasm instruction computes exactly: unsigned compare/divide/remainder,
 * clz/ctz/popcnt, rotations (Java masks the distance, wasm takes it modulo the width: the same), raw bit
 * reinterpretation, NaN tests, and the IEEE-exact Math operations abs/sqrt/floor/ceil/rint(nearest).
 * Division by zero traps where Java throws ArithmeticException, as for '/'.
 */
final class JavaLang {
    static final Set<String> KEYS = Set.of(
            "java.lang.Integer.compareUnsigned(II)I",
            "java.lang.Integer.divideUnsigned(II)I",
            "java.lang.Integer.remainderUnsigned(II)I",
            "java.lang.Integer.toUnsignedLong(I)J",
            "java.lang.Integer.numberOfLeadingZeros(I)I",
            "java.lang.Integer.numberOfTrailingZeros(I)I",
            "java.lang.Integer.bitCount(I)I",
            "java.lang.Integer.rotateLeft(II)I",
            "java.lang.Integer.rotateRight(II)I",
            "java.lang.Long.compareUnsigned(JJ)I",
            "java.lang.Long.divideUnsigned(JJ)J",
            "java.lang.Long.remainderUnsigned(JJ)J",
            "java.lang.Long.numberOfLeadingZeros(J)I",
            "java.lang.Long.numberOfTrailingZeros(J)I",
            "java.lang.Long.bitCount(J)I",
            "java.lang.Long.rotateLeft(JI)J",
            "java.lang.Long.rotateRight(JI)J",
            "java.lang.Float.floatToRawIntBits(F)I",
            "java.lang.Float.intBitsToFloat(I)F",
            "java.lang.Double.doubleToRawLongBits(D)J",
            "java.lang.Double.longBitsToDouble(J)D",
            "java.lang.Float.isNaN(F)Z",
            "java.lang.Double.isNaN(D)Z",
            "java.lang.Math.abs(D)D",
            "java.lang.Math.abs(F)F",
            "java.lang.Math.sqrt(D)D",
            "java.lang.Math.floor(D)D",
            "java.lang.Math.ceil(D)D",
            "java.lang.Math.rint(D)D");

    private JavaLang() {
    }

    static boolean handles(String key) {
        return KEYS.contains(key);
    }
}
