package io.pingvela.sdk;

import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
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

    /** Snapshot of one durable transfer belonging to the current bridge profile. */
    public static final class Transfer {
        public final String transferId, state, direction, key, name, id, kind, error;
        public final long size, bytes, expiresAt;
        public final int chunkSize;
        public final Integer index;
        public final Models.SendReceipt result;

        private Transfer(Map<?, ?> status) throws IOException {
            transferId = required(status, "transferId");
            state = required(status, "state");
            direction = required(status, "direction");
            if (!"upload".equals(direction) && !"download".equals(direction)) throw failure("INVALID_RESPONSE");
            key = required(status, "key");
            name = optional(status, "name");
            id = optional(status, "id");
            kind = optional(status, "kind");
            error = optional(status, "error");
            size = number(status, "size");
            bytes = number(status, "bytes");
            expiresAt = number(status, "expiresAt");
            chunkSize = chunkSize(status);
            long attachment = status.get("index") == null ? 0 : number(status, "index");
            if (attachment < 0 || attachment > Integer.MAX_VALUE) throw failure("INVALID_RESPONSE");
            index = status.get("index") == null ? null : (int) attachment;
            try { result = status.get("result") == null ? null : new Models.SendReceipt(status.get("result")); }
            catch (IllegalArgumentException error) { throw failure("INVALID_RESPONSE"); }
        }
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

    private static String optional(Map<?, ?> value, String field) throws IOException {
        Object v = value.get(field);
        if (v != null && !(v instanceof String)) throw failure("INVALID_RESPONSE");
        return (String) v;
    }

    private static String required(Map<?, ?> value, String field) throws IOException {
        String v = optional(value, field);
        if (v == null || v.isEmpty()) throw failure("INVALID_RESPONSE");
        return v;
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
            this(required(start, "transferId"));
        }

        Job(String handle) throws IOException {
            if (handle == null || handle.isEmpty()) throw failure("INVALID_INPUT");
            id = handle;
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

        Map<?, ?> resume(String direction, Long offset) throws IOException {
            checkCancelled();
            Map<?, ?> status = call("transferResume", input("transferId", id, "offset", offset));
            if (!id.equals(status.get("transferId")) || !direction.equals(status.get("direction")))
                throw failure("TRANSFER_STATE");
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

    /** Discover transfers after reopening a profile. This only lists handles. */
    public List<Transfer> transferList() throws IOException {
        Object items = bridge.request("transferList", input());
        if (!(items instanceof List)) throw failure("INVALID_RESPONSE");
        List<Transfer> result = new ArrayList<>();
        for (Object item : (List<?>) items) {
            if (!(item instanceof Map)) throw failure("INVALID_RESPONSE");
            result.add(new Transfer((Map<?, ?>) item));
        }
        return result;
    }

    /** Cancel any active work and remove the bridge copy. Local files belong to the caller. */
    public void discard(String transferId) throws IOException {
        Job job = new Job(transferId);
        call("transferCancel", job.args);
        call("transferClose", job.args);
    }

    private static long mediaSize(Map<?, ?> status) throws IOException {
        long size = number(status, "size");
        if (size <= 0 || size > MAX_MEDIA) throw failure("INVALID_RESPONSE");
        return size;
    }

    private interface Reader {
        int read(byte[] buffer, int start, int count) throws IOException;
    }

    private static void readFully(Reader source, byte[] buffer, int count) throws IOException {
        int read = 0;
        while (read < count) {
            checkCancelled();
            int n = source.read(buffer, read, count - read);
            if (n <= 0) throw failure("TRANSFER_INCOMPLETE");
            read += n;
        }
        checkCancelled();
    }

    private static void verifyPrefix(Map<?, ?> status, Reader source, long length) throws IOException {
        String expected = required(status, "prefixSha256");
        if (!expected.matches("[0-9a-f]{64}")) throw failure("INVALID_RESPONSE");
        MessageDigest sha;
        try { sha = MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException error) { throw new AssertionError(error); }
        byte[] buffer = new byte[32 << 10];
        try {
            while (length > 0) {
                int count = (int) Math.min(length, buffer.length);
                readFully(source, buffer, count);
                sha.update(buffer, 0, count);
                length -= count;
            }
        } finally { Arrays.fill(buffer, (byte) 0); }
        byte[] digest = sha.digest();
        for (int i = 0; i < digest.length; i++) {
            int value = Integer.parseInt(expected.substring(i * 2, i * 2 + 2), 16);
            if (value != (digest[i] & 255)) throw failure("TRANSFER_PREFIX_MISMATCH");
        }
    }

    /** Supply the original stream from byte zero. A failed prefix check retains the transfer. */
    public Models.SendReceipt resumeUpload(String transferId, InputStream source, Progress progress)
            throws IOException {
        if (source == null) throw failure("INVALID_INPUT");
        Job job = new Job(transferId);
        Map<?, ?> status = job.resume("upload", null);
        Models.SendReceipt receipt;
        if ("staging".equals(status.get("state"))) {
            long size = mediaSize(status);
            long offset = number(status, "bytes");
            if (offset < 0 || offset > size) throw failure("TRANSFER_OFFSET");
            verifyPrefix(status, source::read, offset);
            receipt = upload(job, source, size, offset, chunkSize(status), progress);
        } else {
            receipt = awaitReceipt(job, status, progress, mediaSize(status));
            if (receipt == null) throw failure("SEND_UNCONFIRMED");
        }
        job.release();
        return receipt;
    }

    /** Supply the partial file opened for reading and writing. Only verified prefixes are extended. */
    public long resumeDownload(String transferId, RandomAccessFile destination, Progress progress)
            throws IOException {
        if (destination == null) throw failure("INVALID_INPUT");
        Job job = new Job(transferId);
        long offset = destination.length();
        if (offset > MAX_MEDIA) throw failure("TRANSFER_OFFSET");
        Map<?, ?> status = job.resume("download", offset);
        if ("downloading".equals(status.get("state"))) {
            status = job.await(status, "downloading", progress, null);
            requireReady(status);
            status = job.resume("download", offset);
        }
        requireReady(status);
        if (offset > mediaSize(status)) throw failure("TRANSFER_OFFSET");
        destination.seek(0);
        verifyPrefix(status, destination::read, offset);
        long written = copy(job, status, destination::write, offset, progress);
        job.release();
        return written;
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
            return upload(job, source, size, 0, chunkSize(start), progress);
        } finally { job.release(); }
    }

    private Models.SendReceipt upload(Job job, InputStream source, long size, long offset, int limit,
            Progress progress) throws IOException {
        byte[] buffer = new byte[limit];
        try {
            while (offset < size) {
                checkCancelled();
                int count = (int) Math.min(size - offset, buffer.length);
                readFully(source::read, buffer, count);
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
            Models.SendReceipt receipt = awaitReceipt(job, call("uploadFinish", job.args), progress, size);
            if (receipt != null) return receipt;
        } catch (IOException | RuntimeException error) {
            Map<?, ?> last = job.cancel();
            if (last != null && "cancelled".equals(last.get("state"))) throw error;
            if (last != null && "sent".equals(last.get("state"))) {
                try { return new Models.SendReceipt(last.get("result")); }
                catch (IllegalArgumentException ignored) { /* No reliable receipt. */ }
            }
        }
        throw failure("SEND_UNCONFIRMED");
    }

    private Models.SendReceipt awaitReceipt(Job job, Map<?, ?> status, Progress progress, long size)
            throws IOException {
        status = job.await(status, "sending", progress, size);
        if (!"sent".equals(status.get("state"))) return null;
        try { return new Models.SendReceipt(status.get("result")); }
        catch (IllegalArgumentException error) { throw failure("SEND_UNCONFIRMED"); }
    }

    public long downloadStream(String key, String id, OutputStream destination, int index, Progress progress)
            throws IOException {
        if (destination == null || index < 0) throw failure("INVALID_INPUT");
        checkCancelled();
        Map<?, ?> start = call("downloadStart", input("key", key, "id", id, "index", index));
        Job job = new Job(start);
        boolean paused = false;
        try {
            Map<?, ?> status = job.await(start, "downloading", progress, null);
            paused = "paused".equals(status.get("state"));
            requireReady(status);
            return copy(job, status, destination::write, 0, progress);
        } catch (IOException | RuntimeException error) {
            if (!paused) job.cancel();
            throw error;
        } finally { if (!paused) job.release(); }
    }

    private static void requireReady(Map<?, ?> status) throws IOException {
        if (!"ready".equals(status.get("state"))) {
            if ("paused".equals(status.get("state"))) throw failure("DOWNLOAD_INTERRUPTED");
            if ("TOO_LARGE".equals(status.get("error"))) throw failure("TOO_LARGE");
            if ("cancelled".equals(status.get("state"))) throw failure("DOWNLOAD_CANCELLED");
            throw failure("DOWNLOAD_FAILED");
        }
    }

    private interface Writer {
        void write(byte[] data) throws IOException;
    }

    private long copy(Job job, Map<?, ?> status, Writer destination, long offset, Progress progress)
            throws IOException {
        long size = mediaSize(status);
        int limit = chunkSize(status);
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
    }
}
