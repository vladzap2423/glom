package io.pingvela.sdk;

import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.io.OutputStream;
import java.util.Arrays;
import java.util.Base64;
import java.util.Map;
import static io.pingvela.sdk.PingVela.input;

/** Blocking Direct operations. Run off the UI thread, interrupt the worker to cancel.
 * The caller owns both streams and any partial destination on failure. */
public final class DirectTransfers {
    public interface Progress {
        /** Total is unknown during the remote download. */
        void update(String state, long bytes, Long total);
    }

    private static final long MAX_MEDIA = 256L << 20;
    private static final int MAX_CHUNK = 256 << 10;
    private final GoBridgeTransport bridge;

    public DirectTransfers(GoBridgeTransport bridge) {
        this.bridge = java.util.Objects.requireNonNull(bridge);
    }

    private static PingVelaException failure(String code) { return new PingVelaException(code, 0); }

    private Map<?, ?> call(String operation, Map<String, Object> args) throws IOException {
        Object value = bridge.request(operation, args);
        if (!(value instanceof Map)) throw failure("INVALID_RESPONSE");
        return (Map<?, ?>) value;
    }

    private static long number(Map<?, ?> value, String field) throws IOException {
        Object n = value.get(field);
        if (!(n instanceof Long || n instanceof Integer)) throw failure("INVALID_RESPONSE");
        return ((Number) n).longValue();
    }

    private static int chunkSize(Map<?, ?> status) throws IOException {
        long n = number(status, "chunkSize");
        if (n <= 0 || n > MAX_CHUNK) throw failure("INVALID_RESPONSE");
        return (int) n;
    }

    private static void checkCancelled() throws InterruptedIOException {
        if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException("TRANSFER_CANCELLED");
    }

    private static void pause() throws InterruptedIOException {
        try { Thread.sleep(200); }
        catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("TRANSFER_CANCELLED");
        }
    }

    private final class Job {
        final String id;
        final Map<String, Object> args;

        Job(Map<?, ?> start) throws IOException {
            Object handle = start.get("transferId");
            if (!(handle instanceof String) || ((String) handle).isEmpty()) throw failure("INVALID_RESPONSE");
            id = (String) handle;
            args = input("transferId", id);
        }

        Map<?, ?> await(Map<?, ?> status, String active, Progress progress, Long total) throws IOException {
            while (active.equals(status.get("state"))) {
                if (progress != null) progress.update(active, number(status, "bytes"), total);
                pause();
                status = call("transferStatus", args);
            }
            return status;
        }

        Map<?, ?> cancel() {
            boolean interrupted = Thread.interrupted();
            try {
                Map<?, ?> status = call("transferCancel", args);
                for (int i = 0; i < 5; i++) {
                    if (!"sending".equals(status.get("state")) && !"downloading".equals(status.get("state"))) break;
                    pause();
                    status = call("transferStatus", args);
                }
                return status;
            } catch (IOException ignored) {
                return null;
            } finally {
                if (interrupted) Thread.currentThread().interrupt();
            }
        }

        void release() {
            try { call("transferClose", args); }
            catch (IOException ignored) { /* The bridge expires orphaned handles. */ }
        }
    }

    /** Never retry SEND_UNCONFIRMED automatically. */
    public Models.SendReceipt uploadStream(String key, String name, InputStream source, long size,
            String caption, String reply, String kind, Double duration, Progress progress) throws IOException {
        if (duration != null && (duration < 0 || !Double.isFinite(duration))) throw failure("INVALID_INPUT");
        if (source == null || size <= 0 || name == null || name.isEmpty()) throw failure("INVALID_INPUT");
        if (size > MAX_MEDIA) throw failure("TOO_LARGE");
        checkCancelled();
        Map<?, ?> start = call("uploadStart", input("key", key, "name", name, "size", size,
                "caption", caption, "reply", reply, "kind", kind, "duration", duration));
        Job job = new Job(start);
        try {
            if (!"staging".equals(start.get("state"))) throw failure("INVALID_RESPONSE");
            byte[] buffer = new byte[chunkSize(start)];
            try {
                long offset = 0;
                while (offset < size) {
                    checkCancelled();
                    int count = (int) Math.min(size - offset, buffer.length);
                    int read = 0;
                    while (read < count) {
                        int n = source.read(buffer, read, count - read);
                        if (n <= 0) throw failure("TRANSFER_INCOMPLETE");
                        read += n;
                        checkCancelled();
                    }
                    byte[] data = count == buffer.length ? buffer : Arrays.copyOf(buffer, count);
                    String encoded = Base64.getEncoder().encodeToString(data);
                    Arrays.fill(data, (byte) 0);
                    Map<?, ?> ack = call("uploadChunk", input("transferId", job.id, "offset", offset, "base64", encoded));
                    offset += count;
                    if (!"staging".equals(ack.get("state")) || number(ack, "bytes") != offset)
                        throw failure("TRANSFER_OFFSET");
                    if (progress != null) progress.update("staging", offset, size);
                }
            } finally { Arrays.fill(buffer, (byte) 0); }
            checkCancelled();
            try {
                Map<?, ?> status = job.await(call("uploadFinish", job.args), "sending", progress, size);
                if ("sent".equals(status.get("state"))) return new Models.SendReceipt(status.get("result"));
            } catch (IOException | RuntimeException error) {
                Map<?, ?> last = job.cancel();
                if (last != null && "cancelled".equals(last.get("state"))) throw error;
                if (last != null && "sent".equals(last.get("state"))) {
                    try { return new Models.SendReceipt(last.get("result")); }
                    catch (IllegalArgumentException ignored) { /* No reliable receipt. */ }
                }
            }
            throw failure("SEND_UNCONFIRMED");
        } finally { job.release(); }
    }

    public long downloadStream(String key, String id, OutputStream destination, int index, Progress progress)
            throws IOException {
        if (destination == null || index < 0) throw failure("INVALID_INPUT");
        checkCancelled();
        Map<?, ?> start = call("downloadStart", input("key", key, "id", id, "index", index));
        Job job = new Job(start);
        try {
            Map<?, ?> status = job.await(start, "downloading", progress, null);
            if (!"ready".equals(status.get("state"))) {
                if ("TOO_LARGE".equals(status.get("error"))) throw failure("TOO_LARGE");
                if ("cancelled".equals(status.get("state"))) throw failure("DOWNLOAD_CANCELLED");
                throw failure("DOWNLOAD_FAILED");
            }
            long size = number(status, "size");
            if (size <= 0 || size > MAX_MEDIA) throw failure("INVALID_RESPONSE");
            int limit = chunkSize(status);
            long offset = 0;
            while (offset < size) {
                checkCancelled();
                Map<?, ?> chunk = call("downloadChunk", input("transferId", job.id, "offset", offset));
                int count = (int) Math.min(size - offset, limit);
                Object encoded = chunk.get("base64");
                if (number(chunk, "offset") != offset || !(encoded instanceof String) ||
                        ((String) encoded).length() != (count + 2) / 3 * 4 ||
                        !Boolean.valueOf(offset + count == size).equals(chunk.get("eof")))
                    throw failure("TRANSFER_OFFSET");
                byte[] bytes;
                try { bytes = Base64.getDecoder().decode((String) encoded); }
                catch (IllegalArgumentException error) { throw failure("INVALID_RESPONSE"); }
                try {
                    if (bytes.length != count) throw failure("TRANSFER_OFFSET");
                    checkCancelled();
                    destination.write(bytes);
                } finally { Arrays.fill(bytes, (byte) 0); }
                offset += count;
                if (progress != null) progress.update("copying", offset, size);
            }
            return offset;
        } catch (IOException | RuntimeException error) {
            job.cancel();
            throw error;
        } finally { job.release(); }
    }
}
