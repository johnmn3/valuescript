package org.teavm.classlib.javax.xml.parsers;

import java.io.File;
import java.io.InputStream;
import org.xml.sax.InputSource;
import org.xml.sax.XMLReader;
import org.xml.sax.helpers.DefaultHandler;

/**
 * Stub companion to TSAXParserFactory: instances cannot be created
 * (the factory throws), so these methods are present only so callers
 * link. See TSAXParserFactory for the measured gap.
 */
public class TSAXParser {
    protected TSAXParser() {
    }

    public void parse(InputStream is, DefaultHandler dh) {
        throw new UnsupportedOperationException("TSAXParser.parse: no SAX implementation in spike classlib");
    }

    public void parse(InputSource is, DefaultHandler dh) {
        throw new UnsupportedOperationException("TSAXParser.parse: no SAX implementation in spike classlib");
    }

    public void parse(File f, DefaultHandler dh) {
        throw new UnsupportedOperationException("TSAXParser.parse: no SAX implementation in spike classlib");
    }

    public void parse(String uri, DefaultHandler dh) {
        throw new UnsupportedOperationException("TSAXParser.parse: no SAX implementation in spike classlib");
    }

    public XMLReader getXMLReader() {
        throw new UnsupportedOperationException("TSAXParser.getXMLReader: no SAX implementation in spike classlib");
    }

    public boolean isNamespaceAware() {
        return false;
    }

    public boolean isValidating() {
        return false;
    }
}
