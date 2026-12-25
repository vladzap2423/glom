package io.pingvela.bridge;

/** Test double for the generated gomobile class. */
public final class Bridge {
    public static int closes;
    public static Client open(String provider, String dir, String slot, byte[] key) {
        if (!"MAX".equals(provider) || !dir.startsWith("/") || key.length != 32 || slot.isEmpty())
            throw new IllegalArgumentException();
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
