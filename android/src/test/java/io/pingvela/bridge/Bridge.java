package io.pingvela.bridge;

import java.io.File;

/** Test double for the generated gomobile class. */
public final class Bridge {
    public static int closes;
    public static Client open(String provider, String dir, String slot, byte[] key) {
        if (!("MAX".equals(provider) || "Telegram".equals(provider)) || !new File(dir).isAbsolute() || key.length != 32 || slot.isEmpty())
            throw new IllegalArgumentException();
        return new Client();
    }
    public static byte[] keyCopy;
    public static Client openTelegram(String dir, String slot, byte[] key, String path, long id, String hash) {
        keyCopy = key;
        if (!new File(dir).isAbsolute() || slot.isEmpty() || key.length != 32 || key[0] != 7 ||
                !path.equals(new File(dir, "libtdjson.so").getPath()) || id != 123 ||
                !"0123456789abcdef0123456789abcdef".equals(hash))
            throw new IllegalArgumentException("private detail " + hash);
        return new Client();
    }
    public static final class Client {
        public String call(String operation, String input) {
            if ("enqueue".equals(operation)) throw new IllegalArgumentException("OUTBOX_ID_CONFLICT");
            if ("cancelQueued".equals(operation)) throw new IllegalArgumentException("private detail");
            if ("outbox".equals(operation)) return "[{\"requestId\":\"r\",\"key\":\"k\",\"text\":\"ok\",\"state\":\"sent\",\"messageId\":\"m\",\"createdAt\":1,\"updatedAt\":2}]";
            if (!"send".equals(operation) || !input.contains("hello")) throw new IllegalArgumentException();
            return "{\"note\":\"ok\",\"id\":\"m\",\"receipt\":\"submitted\"}";
        }
        public void close() { closes++; }
    }
}
