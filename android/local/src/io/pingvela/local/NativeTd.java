package io.pingvela.local;

import io.pingvela.sdk.Json;
import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.LinkOption;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

/** One instance per profile. Run calls and close on a worker thread. */
public final class NativeTd implements Td {
    static { System.loadLibrary("pingvela_td"); }
    private static native long create();
    private static native void send(long id, byte[] request);
    private static native byte[] receive(long id);
    private static native void destroy(long id);

    final File files;
    final File uploads;
    private final ChangeFeed feed = new ChangeFeed();
    private final long handle;
    private final Thread reader;
    private final ArrayBlockingQueue<Map<String, Object>> results = new ArrayBlockingQueue<>(1);
    private volatile String waiting;
    private volatile boolean stopped;

    NativeTd() throws IOException {
        this(null);
    }

    private NativeTd(File profile) throws IOException {
        files = profile == null ? null : new File(profile, "files");
        uploads = profile == null ? null : new File(profile, "upload-spool");
        handle = create();
        if (handle == 0) throw new IOException("TD_CREATE_FAILED");
        reader = new Thread(this::read, "PingVela-TD");
        reader.setDaemon(true);
        reader.start();
    }

    /** The caller supplies a private files directory and a persistent base64-encoded random key. */
    public static NativeTd open(File root, UUID slot, int apiId, String apiHash, String databaseKey)
            throws IOException {
        if (apiId <= 0 || !apiHash.matches("[A-Fa-f0-9]{32}") ||
                !databaseKey.matches("[A-Za-z0-9+/]{43}=")) throw new IOException("INVALID_CONFIG");
        File dir = new File(root.getCanonicalFile(), slot.toString());
        if (!dir.getCanonicalFile().equals(dir)) throw new IOException("INVALID_PROFILE_PATH");
        if (!dir.mkdirs() && !dir.isDirectory()) throw new IOException("DIRECTORY_UNAVAILABLE");
        NativeTd client = new NativeTd(dir);
        try {
            Map<String,Object> request = new LinkedHashMap<>();
            request.put("@type", "setTdlibParameters");
            request.put("database_directory", new File(dir, "database").getAbsolutePath());
            request.put("files_directory", client.files.getAbsolutePath());
            request.put("database_encryption_key", databaseKey);
            request.put("use_message_database", true);
            request.put("use_chat_info_database", true);
            request.put("use_file_database", true);
            request.put("api_id", apiId);
            request.put("api_hash", apiHash);
            request.put("system_language_code", "en");
            request.put("device_model", "Android");
            request.put("application_version", "PingVela 0.3.0");
            client.call(request);
            return client;
        } catch (IOException | RuntimeException error) {
            client.close();
            throw error;
        }
    }

    @SuppressWarnings("unchecked")
    private void read() {
        try {
            while (!stopped) {
                byte[] raw = receive(handle);
                if (raw == null) continue;
                Map<String,Object> message = (Map<String,Object>) Json.parse(new String(raw, StandardCharsets.UTF_8));
                String id = waiting;
                if (id != null && id.equals(message.get("@extra"))) results.offer(message);
                else {
                    Object type = message.get("@type");
                    if ("updateFile".equals(type)) releaseUploadedFile(message.get("file"));
                    if (type instanceof String && ChangeFeed.affectsSdk((String) type)) feed.publish();
                }
            }
        } finally {
            stopped = true;
            feed.close();
        }
    }

    @Override public Map<String, Object> changes(String since, int waitMs) throws IOException {
        return feed.changes(since, waitMs);
    }

    @Override public void localChange() {
        feed.publish();
    }

    private void releaseUploadedFile(Object update) {
        if (uploads == null || !(update instanceof Map)) return;
        Map<?, ?> file = (Map<?, ?>) update;
        Object remote = file.get("remote");
        Object local = file.get("local");
        if (!(remote instanceof Map) || !(local instanceof Map)
                || !Boolean.TRUE.equals(((Map<?, ?>) remote).get("is_uploading_completed"))) return;
        Object location = ((Map<?, ?>) local).get("path");
        if (!(location instanceof String) || ((String) location).isEmpty()) return;
        try {
            Path root = uploads.toPath().toRealPath();
            Path path = new File((String) location).toPath().toAbsolutePath().normalize();
            Path batch = path.getParent();
            if (batch == null || !root.equals(batch.getParent()) || !batch.getFileName().toString().startsWith("media-")
                    || !Files.isDirectory(batch, LinkOption.NOFOLLOW_LINKS)
                    || !Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS)) return;
            Telegram.releaseUpload(path);
        } catch (IOException ignored) {
            // If cleanup fails, the file remains subject to the upload spool quota.
        }
    }

    @Override public synchronized Map<String,Object> call(Map<String,Object> input) throws IOException {
        if (stopped) throw new IOException("TD_CLOSED");
        Map<String,Object> request = new LinkedHashMap<>(input);
        results.clear();
        waiting = UUID.randomUUID().toString();
        request.put("@extra", waiting);
        try {
            send(handle, Json.encode(request).getBytes(StandardCharsets.UTF_8));
            long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(30);
            while (!stopped && System.nanoTime() - deadline < 0) {
                Map<String,Object> value = results.poll(250, TimeUnit.MILLISECONDS);
                if (value == null || !waiting.equals(value.remove("@extra"))) continue;
                if ("error".equals(value.get("@type"))) throw new IOException("TD_ERROR_" + value.get("code"));
                return value;
            }
            throw new IOException(stopped ? "TD_CLOSED" : "TD_TIMEOUT");
        } catch (InterruptedException error) {
            Thread.currentThread().interrupt();
            throw new IOException("INTERRUPTED", error);
        } finally {
            waiting = null;
        }
    }

    private boolean destroyed;
    @Override public void close() {
        feed.close();
        stopped = true;
        closeHandle();
    }

    private synchronized void closeHandle() {
        if (destroyed) return;
        boolean interrupted = false;
        while (reader.isAlive()) {
            try { reader.join(); }
            catch (InterruptedException ignored) { interrupted = true; }
        }
        destroy(handle);
        destroyed = true;
        if (interrupted) Thread.currentThread().interrupt();
    }
}
