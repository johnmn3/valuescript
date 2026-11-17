package org.teavm.classlib.javax.xml.stream;

import java.io.InputStream;
import java.io.Reader;

/**
 * Stub: no StAX in the spike classlib (measured 2026-11-10,
 * c0-conformance chunk-05 build: "Class javax.xml.stream.TXMLInputFactory
 * was not found", referenced by clojure.test-clojure.reflect's type
 * tables). The factory exists so classes link; creating a reader throws.
 */
public class TXMLInputFactory {
    public static final String IS_NAMESPACE_AWARE = "javax.xml.stream.isNamespaceAware";
    public static final String IS_VALIDATING = "javax.xml.stream.isValidating";
    public static final String IS_COALESCING = "javax.xml.stream.isCoalescing";
    public static final String IS_REPLACING_ENTITY_REFERENCES = "javax.xml.stream.isReplacingEntityReferences";
    public static final String IS_SUPPORTING_EXTERNAL_ENTITIES = "javax.xml.stream.isSupportingExternalEntities";
    public static final String SUPPORT_DTD = "javax.xml.stream.supportDTD";
    public static final String REPORTER = "javax.xml.stream.reporter";
    public static final String RESOLVER = "javax.xml.stream.resolver";
    public static final String ALLOCATOR = "javax.xml.stream.allocator";

    protected TXMLInputFactory() {
    }

    public static TXMLInputFactory newInstance() {
        return new TXMLInputFactory();
    }

    public static TXMLInputFactory newFactory() {
        return new TXMLInputFactory();
    }

    public TXMLStreamReader createXMLStreamReader(InputStream stream) {
        throw new UnsupportedOperationException("StAX: no XML stream reader in spike classlib");
    }

    public TXMLStreamReader createXMLStreamReader(Reader reader) {
        throw new UnsupportedOperationException("StAX: no XML stream reader in spike classlib");
    }

    public TXMLStreamReader createXMLStreamReader(String systemId, InputStream stream) {
        throw new UnsupportedOperationException("StAX: no XML stream reader in spike classlib");
    }

    public void setProperty(String name, Object value) {
    }

    public Object getProperty(String name) {
        return null;
    }

    public boolean isPropertySupported(String name) {
        return false;
    }
}
