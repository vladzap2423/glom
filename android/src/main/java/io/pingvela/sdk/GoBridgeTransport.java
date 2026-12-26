package io.pingvela.sdk;

import java.io.Closeable;
import java.io.File;
import java.io.IOException;
import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.locks.ReentrantReadWriteLock;

/** Local transport for an optional gomobile AAR. Reflection runs only when opening a profile. */
public final class GoBridgeTransport implements Transport, Closeable {
    /** Boundary for a generated gomobile client, also useful for testing. */
    public interface Client extends Closeable {
        String call(String operation, String inputJSON) throws IOException;
    }

    private final String slot, provider;
    private final Client client;
    private final ReentrantReadWriteLock lifecycle = new ReentrantReadWriteLock();
    private boolean closed;

    public GoBridgeTransport(String provider, UUID slot, Client client) {
        validate(provider, slot);
        this.provider = provider;
        this.slot = slot.toString();
        this.client = java.util.Objects.requireNonNull(client);
    }

    private static void validate(String provider, UUID slot) {
        if (!("MAX".equals(provider) || "WhatsApp".equals(provider) || "Telegram".equals(provider)) || slot == null ||
                slot.equals(new UUID(0, 0))) throw new IllegalArgumentException("Invalid bridge profile");
    }

    /** Requires the optional gomobile AAR in the application's dependencies. */
    public static GoBridgeTransport open(String provider, File directory, UUID slot, byte[] key) throws IOException {
        if ("Telegram".equals(provider)) throw new IllegalArgumentException("Use openTelegram");
        return openProfile(provider, directory, slot, key, (bridge, dir, id, copy) ->
                bridge.getMethod("open", String.class, String.class, String.class, byte[].class)
                        .invoke(null, provider, dir, id, copy));
    }

    /** Use only the TDLib library packaged with the app, from its private nativeLibraryDir. */
    public static GoBridgeTransport openTelegram(File directory, UUID slot, byte[] key,
            String tdlibPath, long apiId, String apiHash) throws IOException {
        if (apiId <= 0 || apiId > Integer.MAX_VALUE || apiHash == null || !apiHash.matches("[0-9a-fA-F]{32}"))
            throw new IllegalArgumentException("Invalid Telegram configuration");
        String library = checkedLibrary(tdlibPath);
        return openProfile("Telegram", directory, slot, key, (bridge, dir, id, copy) ->
                bridge.getMethod("openTelegram", String.class, String.class, byte[].class,
                        String.class, long.class, String.class)
                        .invoke(null, dir, id, copy, library, apiId, apiHash));
    }

    /** Opens a Telegram profile restored from backup. Restored profiles have no TDLib credentials. */
    public static GoBridgeTransport openRestoredTelegram(File directory, UUID slot, byte[] key) throws IOException {
        return openProfile("Telegram", directory, slot, key, (bridge, dir, id, copy) ->
                bridge.getMethod("open", String.class, String.class, String.class, byte[].class)
                        .invoke(null, "Telegram", dir, id, copy));
    }

    private static String checkedLibrary(String path) {
        if (path != null && path.indexOf(0) < 0) {
            File file = new File(path);
            try {
                if (file.isAbsolute() && "libtdjson.so".equals(file.getName()) &&
                        path.equals(file.getCanonicalPath()) &&
                        noLinkedParent(file.toPath()) &&
                        java.nio.file.Files.isRegularFile(file.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS) &&
                        file.canRead()) return path;
            } catch (IOException | SecurityException ignored) { /* Never include paths in errors. */ }
        }
        throw new IllegalArgumentException("Invalid TDLib library");
    }

    // On Windows getCanonicalPath() can preserve a directory symlink.
    // Inspect each ancestor separately before passing the library to the bridge.
    private static boolean noLinkedParent(java.nio.file.Path file) {
        for (java.nio.file.Path parent = file.getParent(); parent != null; parent = parent.getParent()) {
            if (!java.nio.file.Files.isDirectory(parent, java.nio.file.LinkOption.NOFOLLOW_LINKS) ||
                    java.nio.file.Files.isSymbolicLink(parent)) return false;
        }
        return true;
    }

    private interface Opener {
        Object open(Class<?> bridge, String directory, String slot, byte[] key) throws ReflectiveOperationException;
    }

    private static GoBridgeTransport openProfile(String provider, File directory, UUID slot, byte[] key,
            Opener opener) throws IOException {
        validate(provider, slot);
        if (directory == null || !directory.isAbsolute() || key == null || key.length != 32)
            throw new IllegalArgumentException("Invalid bridge configuration");
        byte[] copy = key.clone();
        try {
            Class<?> bridge = Class.forName("io.pingvela.bridge.Bridge");
            Object handle = opener.open(bridge, directory.getPath(), slot.toString(), copy);
            Method call = handle.getClass().getMethod("call", String.class, String.class);
            Method close = handle.getClass().getMethod("close");
            Client client = new Client() {
                public String call(String operation, String json) throws IOException {
                    try { return (String) call.invoke(handle, operation, json); }
                    catch (java.lang.reflect.InvocationTargetException error) {
                        Throwable cause = error.getCause();
                        String code = cause == null ? null : cause.getMessage();
                        if (code != null && Arrays.asList("transferList", "transferResume", "uploadStart", "uploadChunk", "uploadFinish",
                                "downloadStart", "downloadChunk", "transferStatus", "transferCancel", "transferClose")
                                .contains(operation) && Arrays.asList("TRANSFER_RESUME_REQUIRED", "ATTACHMENT_CHANGED", "TRANSFER_STORAGE", "NOT_AUTHORIZED", "TRANSFER_BUSY", "TRANSFER_STATE",
                                "TRANSFER_NOT_FOUND", "TRANSFER_INCOMPLETE", "TRANSFER_OFFSET", "TOO_LARGE",
                                "INVALID_INPUT", "RESTORED_READ_ONLY", "UNSUPPORTED").contains(code))
                            throw new PingVelaException(code, 0);
                        if (("enqueue".equals(operation) || "outbox".equals(operation) ||
                                "cancelQueued".equals(operation) || "resolveQueued".equals(operation)) &&
                                ("OUTBOX_ID_CONFLICT".equals(code) || "OUTBOX_STATE_CONFLICT".equals(code) ||
                                "OUTBOX_NOT_FOUND".equals(code) || "INVALID_INPUT".equals(code) ||
                                "RESTORED_READ_ONLY".equals(code))) throw new PingVelaException(code, 0);
                        throw failure();
                    }
                    catch (ReflectiveOperationException | LinkageError error) { throw failure(); }
                }
                public void close() throws IOException {
                    try { close.invoke(handle); }
                    catch (ReflectiveOperationException | LinkageError error) { throw failure(); }
                }
            };
            return new GoBridgeTransport(provider, slot, client);
        } catch (ReflectiveOperationException | LinkageError error) {
            throw failure();
        } finally { Arrays.fill(copy, (byte) 0); }
    }

    private static PingVelaException failure() { return new PingVelaException("BRIDGE_ERROR", 0); }

    @Override public Object request(String path, Map<String, Object> input) throws IOException {
        lifecycle.readLock().lock();
        try {
            if (closed) throw new PingVelaException("BRIDGE_CLOSED", 0);
            if ("accounts/list".equals(path)) {
                Map<String, Object> account = new LinkedHashMap<>();
                account.put("id", slot); account.put("source", provider);
                return Collections.singletonList(account);
            }
            if ("accounts/create".equals(path)) throw new PingVelaException("UNSUPPORTED_OPERATION", 0);
            String operation = path;
            if (path.startsWith("accounts/")) {
                String rest = path.substring("accounts/".length());
                int slash = rest.indexOf('/');
                if (slash >= 0) {
                    if (!slot.equals(rest.substring(0, slash))) throw new PingVelaException("ACCOUNT_NOT_FOUND", 0);
                    operation = rest.substring(slash + 1);
                } else operation = rest;
            }
            if (!operation.matches("[a-zA-Z]+")) throw new PingVelaException("INVALID_INPUT", 0);
            String result = client.call(operation, Json.encode(input));
            try { return Json.parse(result); }
            catch (RuntimeException error) { throw new PingVelaException("INVALID_RESPONSE", 0); }
        } finally { lifecycle.readLock().unlock(); }
    }

    @Override public void close() throws IOException {
        lifecycle.writeLock().lock();
        try {
            if (!closed) {
                closed = true;
                client.close();
            }
        } finally { lifecycle.writeLock().unlock(); }
    }
}
