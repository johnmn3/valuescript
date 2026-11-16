package org.teavm.classlib.java.io;
public class TLineNumberReader extends java.io.BufferedReader { int ln=1; public TLineNumberReader(java.io.Reader r){super(r);} public int getLineNumber(){return ln;} public void setLineNumber(int n){ln=n;} }
