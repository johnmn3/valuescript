package org.xml.sax;
public class SAXException extends Exception {
  public SAXException() { super(); }
  public SAXException(String m) { super(m); }
  public SAXException(Exception e) { super(e == null ? null : e.getMessage()); }
  public SAXException(String m, Exception e) { super(m); }
}
