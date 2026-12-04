package ejt.slice;

/** A method outside the slice's subset: it is left to the tier below, never compiled wrongly. */
public final class UnsupportedInSlice extends RuntimeException {
    public UnsupportedInSlice(String message) {
        super(message);
    }
}
