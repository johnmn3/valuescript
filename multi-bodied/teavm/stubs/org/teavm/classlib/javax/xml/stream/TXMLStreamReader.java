package org.teavm.classlib.javax.xml.stream;
import javax.xml.stream.XMLStreamException;
public interface TXMLStreamReader {
  int next() throws TXMLStreamException;
  boolean hasNext() throws TXMLStreamException;
  void close() throws TXMLStreamException;
  String getLocalName();
  String getNamespaceURI();
  String getText();
  Object getProperty(String name);
}
