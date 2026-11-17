package org.teavm.classlib.java.io;

/**
 * Classlib completion (Lane G, R1 named widening): the JDK's
 * ObjectStreamField has no classlib counterpart, so a retained
 * <clinit> that builds a serialPersistentFields array — the JDK's
 * org.xml.sax.SAXException is the measured case — fails the build
 * with "Class java.io.ObjectStreamField was not found". Mirrors the
 * JDK's field-descriptor surface: the two constructors and the
 * accessors the serialization machinery reads. The offset is
 * assigned by the stream machinery where it exists
 * (setOffset package-private in the JDK, kept so here).
 */
public class TObjectStreamField {
    private final String name;
    private final Class<?> type;
    private final boolean unshared;
    private int offset;

    public TObjectStreamField(String name, Class<?> type) {
        this(name, type, false);
    }

    public TObjectStreamField(String name, Class<?> type, boolean unshared) {
        this.name = name;
        this.type = type;
        this.unshared = unshared;
    }

    public String getName() {
        return name;
    }

    public Class<?> getType() {
        return type;
    }

    public int getOffset() {
        return offset;
    }

    void setOffset(int offset) {
        this.offset = offset;
    }

    public boolean isUnshared() {
        return unshared;
    }

    @Override
    public String toString() {
        return name + " " + type;
    }
}
