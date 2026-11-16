package org.xml.sax.helpers;

import org.xml.sax.Attributes;
import org.xml.sax.ContentHandler;
import org.xml.sax.InputSource;
import org.xml.sax.Locator;
import org.xml.sax.SAXException;

/** Stub org.xml.sax.helpers.DefaultHandler: no-op ContentHandler
 *  implementation (clojure.lang.XMLHandler extends this class, so it
 *  must exist and link; no SAX parser exists in the spike classlib). */
public class DefaultHandler implements ContentHandler {
    public DefaultHandler() {
    }

    public InputSource resolveEntity(String publicId, String systemId) {
        return null;
    }

    public void notationDecl(String name, String publicId, String systemId) {
    }

    public void unparsedEntityDecl(String name, String publicId, String systemId, String notationName) {
    }

    public void setDocumentLocator(Locator locator) {
    }

    public void startDocument() throws SAXException {
    }

    public void endDocument() throws SAXException {
    }

    public void startPrefixMapping(String prefix, String uri) throws SAXException {
    }

    public void endPrefixMapping(String prefix) throws SAXException {
    }

    public void startElement(String uri, String localName, String qName, Attributes attributes) throws SAXException {
    }

    public void endElement(String uri, String localName, String qName) throws SAXException {
    }

    public void characters(char[] ch, int start, int length) throws SAXException {
    }

    public void ignorableWhitespace(char[] ch, int start, int length) throws SAXException {
    }

    public void processingInstruction(String target, String data) throws SAXException {
    }

    public void skippedEntity(String name) throws SAXException {
    }

    public void warning(org.xml.sax.SAXParseException e) throws SAXException {
    }

    public void error(org.xml.sax.SAXParseException e) throws SAXException {
    }

    public void fatalError(org.xml.sax.SAXParseException e) throws SAXException {
        throw e;
    }
}
