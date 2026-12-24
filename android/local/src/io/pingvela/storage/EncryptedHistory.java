package io.pingvela.storage;

import java.nio.charset.StandardCharsets;
import java.io.Closeable;

/** A single SQLCipher account. Use try-with-resources and call off the UI thread. */
public final class EncryptedHistory implements Closeable {
    static { System.loadLibrary("pingvela_storage"); }
    private long handle;
    private static native long open(byte[] path, byte[] account, byte[] key);
    private static native byte[] invoke(long handle, byte[] request);
    private static native void release(long handle);
    private static byte[] utf8(String value) {
        if (value == null || value.isEmpty() || value.indexOf(0) >= 0)
            throw new IllegalArgumentException("Invalid UTF-8 field");
        return value.getBytes(StandardCharsets.UTF_8);
    }
    public EncryptedHistory(String path, String account, byte[] key) {
        if (key == null || key.length != 32) throw new IllegalArgumentException("Expected 32-byte key");
        handle = open(utf8(path), utf8(account), key);
        if (handle == 0) throw new IllegalStateException("Cannot open encrypted history");
    }
    public synchronized String call(String json) {
        if (handle == 0) throw new IllegalStateException("Closed");
        byte[] response = invoke(handle, utf8(json));
        if (response == null) throw new IllegalStateException("Storage error");
        return new String(response, StandardCharsets.UTF_8);
    }
    @Override public synchronized void close() {
        if (handle != 0) release(handle);
        handle = 0;
    }
}
