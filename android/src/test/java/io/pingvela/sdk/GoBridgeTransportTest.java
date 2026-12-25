package io.pingvela.sdk;

import java.io.File;
import java.io.IOException;
import java.util.UUID;

public final class GoBridgeTransportTest {
    public static void run() throws IOException {
        UUID slot = UUID.randomUUID();
        byte[] key = new byte[32];
        GoBridgeTransport transport = GoBridgeTransport.open("MAX", new File("/tmp/test"), slot, key);
        PingVela api = new PingVela(transport);
        if (!api.listAccounts().get(0).id.equals(slot.toString())) throw new AssertionError();
        if (!api.account(slot).sendWithReceipt("k", "hello", null).receipt.equals("submitted"))
            throw new AssertionError();
        try {
            api.account(UUID.randomUUID()).send("k", "hello");
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"ACCOUNT_NOT_FOUND".equals(e.code)) throw e;
        }
        if (!"m".equals(api.account(slot).outbox().get(0).messageId)) throw new AssertionError();
        try {
            api.enqueue("r", "k", "different", null);
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"OUTBOX_ID_CONFLICT".equals(e.code)) throw e;
        }
        try {
            api.cancelQueued("r");
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"BRIDGE_ERROR".equals(e.code)) throw e;
        }
        transport.close(); transport.close();
        if (io.pingvela.bridge.Bridge.closes != 1) throw new AssertionError();
        try {
            api.send("k", "hello");
            throw new AssertionError();
        } catch (PingVelaException e) {
            if (!"BRIDGE_CLOSED".equals(e.code)) throw e;
        }
    }
}
