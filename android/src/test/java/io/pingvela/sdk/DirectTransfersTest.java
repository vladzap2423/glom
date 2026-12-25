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
        if (!op.endsWith("Start") && !"job".equals(in.get("transferId"))) throw new AssertionError();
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
    }
}
