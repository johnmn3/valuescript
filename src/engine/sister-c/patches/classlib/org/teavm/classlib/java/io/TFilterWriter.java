package org.teavm.classlib.java.io;

import java.io.IOException;

// THE SISTER'S: java.io.FilterWriter, which TeaVM 0.14.1 lacks.
public abstract class TFilterWriter extends TWriter {
    protected TWriter out;

    protected TFilterWriter(TWriter out) {
        super(out);
        this.out = out;
    }

    @Override
    public void write(int c) throws IOException {
        out.write(c);
    }

    @Override
    public void write(char[] buf, int off, int len) throws IOException {
        out.write(buf, off, len);
    }

    @Override
    public void write(String str, int off, int len) throws IOException {
        out.write(str, off, len);
    }

    @Override
    public void flush() throws IOException {
        out.flush();
    }

    @Override
    public void close() throws IOException {
        out.close();
    }
}
