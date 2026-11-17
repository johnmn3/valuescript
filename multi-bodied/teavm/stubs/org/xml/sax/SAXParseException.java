package org.xml.sax;
import org.xml.sax.Locator;
public class SAXParseException extends SAXException {
  public SAXParseException(String m, Locator locator) { super(m); }
  public SAXParseException(String m, String publicId, String systemId, int lineNumber, int columnNumber) { super(m); }
  public String getPublicId() { return null; }
  public String getSystemId() { return null; }
  public int getLineNumber() { return -1; }
  public int getColumnNumber() { return -1; }
}
