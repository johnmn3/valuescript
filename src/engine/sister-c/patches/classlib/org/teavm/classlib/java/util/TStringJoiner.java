package org.teavm.classlib.java.util;


// THE SISTER'S: java.util.StringJoiner, which TeaVM 0.14.1 lacks.
public final class TStringJoiner {
    private final String prefix;
    private final String delimiter;
    private final String suffix;
    private StringBuilder value;
    private String emptyValue;

    public TStringJoiner(CharSequence delimiter) {
        this(delimiter, "", "");
    }

    public TStringJoiner(CharSequence delimiter, CharSequence prefix, CharSequence suffix) {
        this.prefix = prefix.toString();
        this.delimiter = delimiter.toString();
        this.suffix = suffix.toString();
    }

    public TStringJoiner setEmptyValue(CharSequence emptyValue) {
        this.emptyValue = emptyValue.toString();
        return this;
    }

    public TStringJoiner add(CharSequence s) {
        String t = String.valueOf(s);
        value = value == null ? new StringBuilder() : value.append(delimiter);
        value.append(t);
        return this;
    }

    public TStringJoiner merge(TStringJoiner other) {
        return other.value == null ? this : add(other.value.toString());
    }

    public int length() {
        return toString().length();
    }

    @Override
    public String toString() {
        return value == null && emptyValue != null ? emptyValue : prefix + (value == null ? "" : value) + suffix;
    }
}
