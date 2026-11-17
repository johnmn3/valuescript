package org.teavm.classlib.javax.xml.parsers;

/**
 * Stub: TeaVM 0.14.1's classlib has no javax.xml.parsers at all
 * (measured 2026-11-10, c0-conformance chunk-01 build: "Class
 * javax.xml.parsers.TSAXParserFactory was not found", severe, from
 * clojure.xml/sax-parser). The factory exists so classes link and
 * load; producing a parser is not supported by the spike classlib, so
 * newSAXParser throws — XML parsing on the body is a named gap
 * (a real SAX implementation is C1 classlib work).
 */
public class TSAXParserFactory {
    private boolean namespaceAware;
    private boolean validating;

    protected TSAXParserFactory() {
    }

    public static TSAXParserFactory newInstance() {
        return new TSAXParserFactory();
    }

    public static TSAXParserFactory newInstance(String factoryClassName, ClassLoader classLoader) {
        return new TSAXParserFactory();
    }

    public TSAXParser newSAXParser() {
        throw new UnsupportedOperationException("TSAXParser: no SAX implementation in spike classlib");
    }

    public void setNamespaceAware(boolean awareness) {
        this.namespaceAware = awareness;
    }

    public boolean isNamespaceAware() {
        return namespaceAware;
    }

    public void setValidating(boolean validating) {
        this.validating = validating;
    }

    public boolean isValidating() {
        return validating;
    }
}
