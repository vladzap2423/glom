package io.pingvela.sdk;

import java.io.*;
import java.util.*;
import static io.pingvela.sdk.PingVela.input;

final class DirectTransfersTest implements GoBridgeTransport.Client {
    private int closed, cancelled, finishes;
    private long bytes;
    private boolean uncertain, corrupt;
    private final byte[] data = {1,2,3};
    public void close() {}

    public String call(String op, String json) {
        Map<?, ?> in = Models.object(Json.parse(json));
        if (!"transferList".equals(op) && !op.endsWith("Start") && !"job".equals(in.get("transferId"))) throw new AssertionError();
        if ("transferList".equals(op) || "transferResume".equals(op) ||
                ("transferStatus".equals(op) && resumes > 0)) return recover(op, in);
        String state = "staging";
        switch (op) {
            case "uploadStart": bytes = 0; break;
            case "uploadChunk":
                if (!Long.valueOf(bytes).equals(in.get("offset"))) throw new AssertionError();
                for (byte b : Base64.getDecoder().decode((String) in.get("base64"))) {
                    if (b != data[(int) bytes++]) throw new AssertionError();
                }
                break;
            case "uploadFinish":
                finishes++;
                state = uncertain ? "uncertain" : "sent";
                break;
            case "downloadStart": state = "downloading"; break;
            case "transferStatus": state = "ready"; break;
            case "downloadChunk":
                int off = ((Number) in.get("offset")).intValue();
                int end = Math.min(off + 2, data.length);
                return Json.encode(input("offset", corrupt ? off + 1 : off, "eof", end == data.length,
                        "base64", Base64.getEncoder().encodeToString(Arrays.copyOfRange(data, off, end))));
            case "transferCancel": cancelled++; state = "cancelled"; break;
            case "transferClose": closed++; return "{}";
            default: throw new AssertionError(op);
        }
        return Json.encode(input("state", state, "bytes", bytes, "size", 3, "chunkSize", 2,
                "transferId", "job", "result", "sent".equals(state) ? input("note", "ok") : null));
    }

    static void run() throws IOException {
        DirectTransfersTest fake = new DirectTransfersTest();
        DirectTransfers api = new DirectTransfers(new GoBridgeTransport("Telegram", UUID.randomUUID(), fake));
        List<Long> offsets = new ArrayList<>();
        DirectTransfers.Progress track = (state, n, total) -> offsets.add(n);
        Models.SendReceipt r = api.uploadStream("k", "f", new ByteArrayInputStream(fake.data), 3,
                null, null, null, null, track);
        if (!"ok".equals(r.note) || !offsets.equals(Arrays.asList(2L, 3L))) throw new AssertionError();
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        if (api.downloadStream("k", "m", out, 0, null) != 3 || !Arrays.equals(out.toByteArray(), fake.data))
            throw new AssertionError();
        fake.uncertain = true;
        try {
            api.uploadStream("k", "f", new ByteArrayInputStream(fake.data), 3, null, null, null, null, null);
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"SEND_UNCONFIRMED".equals(e.code)) throw e;
        }
        fake.corrupt = true;
        try {
            api.downloadStream("k", "m", out, 0, null);
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"TRANSFER_OFFSET".equals(e.code) || out.size() != 3) throw e;
        }
        try {
            api.downloadStream("k", "m", out, 0, (s, n, total) -> Thread.currentThread().interrupt());
            throw new AssertionError();
        } catch (InterruptedIOException expected) {
            if (!Thread.interrupted()) throw new AssertionError();
        }
        if (fake.finishes != 2 || fake.closed != 5 || fake.cancelled != 2) throw new AssertionError();
        recovery();
    }

    private String state = "staging";
    private int resumes, polls;
    private static final String PREFIX = "a12871fee210fb8619291eaea194581cbd2531e4b23759d225f6806923f63222";

    private String recover(String op, Map<?, ?> in) {
        boolean upload = "staging".equals(state) || "uncertain".equals(state) || "sent".equals(state);
        String hash = null;
        switch (op) {
            case "transferList":
                if (!in.isEmpty()) throw new AssertionError();
                break;
            case "transferResume":
                resumes++;
                if (upload ? in.containsKey("offset") : !Long.valueOf(2).equals(in.get("offset")))
                    throw new AssertionError();
                if ("paused".equals(state)) state = "downloading";
                else if ("staging".equals(state) || "ready".equals(state)) hash = PREFIX;
                break;
            case "transferStatus":
                if (!"downloading".equals(state)) throw new AssertionError();
                polls++;
                state = "ready";
                break;
            default: throw new AssertionError(op);
        }
        Map<String, Object> status = input("transferId", "job", "key", "k", "direction", upload ? "upload" : "download",
                "state", state, "size", 3, "bytes", bytes, "chunkSize", 2, "expiresAt", 1800000000000L,
                "prefixSha256", hash, "result", "sent".equals(state) ? input("note", "ok") : null);
        return Json.encode("transferList".equals(op) ? Collections.singletonList(status) : status);
    }

    private static void recovery() throws IOException {
        DirectTransfersTest fake = new DirectTransfersTest();
        DirectTransfers api = new DirectTransfers(new GoBridgeTransport("MAX", UUID.randomUUID(), fake));
        fake.bytes = 2;
        DirectTransfers.Transfer item = api.transferList().get(0);
        if (!"job".equals(item.transferId) || item.bytes != 2 || !"upload".equals(item.direction)
                || item.expiresAt != 1800000000000L) throw new AssertionError();
        try {
            api.resumeUpload(item.transferId, new ByteArrayInputStream(new byte[]{1, 0, 3}), null);
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"TRANSFER_PREFIX_MISMATCH".equals(e.code) || fake.closed != 0 || fake.cancelled != 0) throw e;
        }
        if (!"ok".equals(api.resumeUpload("job", new ByteArrayInputStream(fake.data), null).note)
                || fake.bytes != 3 || fake.finishes != 1 || fake.closed != 1) throw new AssertionError();
        fake.state = "uncertain";
        try {
            api.resumeUpload("job", new ByteArrayInputStream(fake.data), null);
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"SEND_UNCONFIRMED".equals(e.code) || fake.finishes != 1 || fake.closed != 1) throw e;
        }
        fake.state = "sent";
        if (!"ok".equals(api.resumeUpload("job", new ByteArrayInputStream(fake.data), null).note)
                || fake.finishes != 1) throw new AssertionError();

        File file = File.createTempFile("pingvela-test", ".part");
        fake.state = "paused";
        fake.resumes = 0;
        try (RandomAccessFile partial = new RandomAccessFile(file, "rw")) {
            partial.write(new byte[]{1, 0});
            try {
                api.resumeDownload("job", partial, null);
                throw new AssertionError();
            } catch (PingVelaException e) {
                if (!"TRANSFER_PREFIX_MISMATCH".equals(e.code) || fake.closed != 2 || fake.cancelled != 0
                        || partial.length() != 2 || fake.resumes != 2 || fake.polls != 1) throw e;
            }
            partial.seek(1);
            if (partial.read() != 0) throw new AssertionError();
            partial.seek(1);
            partial.write(2);
            if (api.resumeDownload("job", partial, null) != 3 || partial.length() != 3) throw new AssertionError();
            partial.seek(0);
            byte[] copy = new byte[3];
            partial.readFully(copy);
            if (!Arrays.equals(copy, fake.data)) throw new AssertionError();
        } finally { java.nio.file.Files.delete(file.toPath()); }
        api.discard("job");
        if (fake.closed != 4 || fake.cancelled != 1) throw new AssertionError();
    }
}
