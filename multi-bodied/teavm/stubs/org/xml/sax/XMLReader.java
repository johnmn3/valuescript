package org.xml.sax;
import org.xml.sax.ContentHandler;
import org.xml.sax.InputSource;
import org.xml.sax.SAXException;
public interface XMLReader {
  boolean getFeature(String name) throws SAXException;
  void setFeature(String name, boolean value) throws SAXException;
  Object getProperty(String name) throws SAXException;
  void setProperty(String name, Object value) throws SAXException;
  void setContentHandler(ContentHandler handler);
  ContentHandler getContentHandler();
  void parse(InputSource input) throws java.io.IOException, SAXException;
  void parse(String systemId) throws java.io.IOException, SAXException;
}
