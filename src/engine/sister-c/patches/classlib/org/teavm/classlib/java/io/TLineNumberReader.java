package org.teavm.classlib.java.io;

import java.io.IOException;

// THE SISTER'S: java.io.LineNumberReader, which TeaVM 0.14.1 lacks.
public class TLineNumberReader extends TBufferedReader {
    private int line;
    private int markedLine;
    private boolean cr;
    private boolean markedCr;

    public TLineNumberReader(TReader in) {
        super(in);
    }

    public TLineNumberReader(TReader in, int size) {
        super(in, size);
    }

    public void setLineNumber(int lineNumber) {
        line = lineNumber;
    }

    public int getLineNumber() {
        return line;
    }

    // a terminator is \n, \r or \r\n, and read() answers each as one \n
    @Override
    public int read() throws IOException {
        int c = super.read();
        if (cr && c == '\n') {
            c = super.read();
        }
        cr = c == '\r';
        if (c == '\n' || c == '\r') {
            line++;
            return '\n';
        }
        return c;
    }

    // as the JDK's: the characters unchanged, the terminators counted
    @Override
    public int read(char[] b, int off, int len) throws IOException {
        int n = super.read(b, off, len);
        for (int i = off; i < off + n; i++) {
            char c = b[i];
            if (c == '\r' || c == '\n' && !cr) {
                line++;
            }
            cr = c == '\r';
        }
        return n;
    }

    @Override
    public String readLine() throws IOException {
        StringBuilder s = null;
        while (true) {
            int c = super.read();
            if (cr && c == '\n') {
                c = super.read();
            }
            cr = false;
            if (c == -1) {
                if (s != null) {
                    line++;
                }
                return s == null ? null : s.toString();
            }
            if (s == null) {
                s = new StringBuilder();
            }
            if (c == '\n' || c == '\r') {
                cr = c == '\r';
                line++;
                return s.toString();
            }
            s.append((char) c);
        }
    }

    @Override
    public long skip(long n) throws IOException {
        if (n < 0) {
            throw new IllegalArgumentException();
        }
        long all = 0;
        while (all < n && read() != -1) {
            all++;
        }
        return all;
    }

    @Override
    public void mark(int limit) throws IOException {
        super.mark(limit);
        markedLine = line;
        markedCr = cr;
    }

    @Override
    public void reset() throws IOException {
        super.reset();
        line = markedLine;
        cr = markedCr;
    }
}
