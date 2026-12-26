package org.teavm.classlib.java.net.impl;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;

import org.teavm.classlib.java.net.THttpURLConnection;
import org.teavm.classlib.java.net.TURL;

/**
 * java.net.HttpURLConnection on TeaVM's C target. TeaVM 0.14.1's own is written over the browser's XMLHttpRequest, whose
 * methods have no C: a seat that reached java.net.URL.openConnection did not compile (MEASURED 2026-12-25, commons-io's
 * IOUtils: "call to undeclared function 'meth_otja_XMLHttpRequest_open'"). A seat has no HTTP client, and says so where
 * one is used, as an IOException a caller already handles.
 */
public class TXHRURLConnection extends THttpURLConnection {
    public TXHRURLConnection(TURL url) {
        super(url);
    }

    @Override
    public void connect() throws IOException {
        throw new IOException("no HTTP client in the Java this program compiled: " + url);
    }

    @Override
    public void disconnect() {
        connected = false;
    }

    @Override
    public InputStream getInputStream() throws IOException {
        connect();
        return null;
    }

    @Override
    public OutputStream getOutputStream() throws IOException {
        connect();
        return null;
    }

    @Override
    public int getResponseCode() throws IOException {
        connect();
        return -1;
    }
}
