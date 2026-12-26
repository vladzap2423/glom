package io.pingvela.sdk;

import java.io.File;
import java.io.IOException;
import java.util.UUID;
import java.nio.file.Files;
import java.nio.file.Path;
import io.pingvela.bridge.Bridge;

public final class GoBridgeTransportTest {
    public static void run() throws IOException {
        UUID slot = UUID.randomUUID();
        byte[] key = new byte[32];
        File temp = new File(System.getProperty("java.io.tmpdir")).getAbsoluteFile();
        GoBridgeTransport transport = GoBridgeTransport.open("MAX", new File(temp, "test"), slot, key);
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
        testTelegram(slot);
        try (GoBridgeTransport restored = GoBridgeTransport.openRestoredTelegram(new File(temp, "restored"), slot, key)) {
            Models.Account account = new PingVela(restored).listAccounts().get(0);
            if (!"Telegram".equals(account.source) || !slot.toString().equals(account.id)) throw new AssertionError();
        }
    }

    private static void testTelegram(UUID slot) throws IOException {
        Path dir = Files.createTempDirectory("pv-bridge").toRealPath();
        Path library = dir.resolve("libtdjson.so");
        String hash = "0123456789abcdef0123456789abcdef";
        byte[] key = new byte[32];
        key[0] = 7;
        try {
            for (String path : new String[]{null, "libtdjson.so", library.toString(), dir + "/../libtdjson.so",
                    "https://example.invalid/libtdjson.so", dir + "/a\0/libtdjson.so"}) {
                reject(dir, slot, key, path, 123, hash);
            }
            Files.createSymbolicLink(library, dir.resolve("target.so"));
            try {
                Files.createFile(dir.resolve("target.so"));
                reject(dir, slot, key, library.toString(), 123, hash);
                reject(dir, slot, key, dir.resolve("target.so").toString(), 123, hash);
            } finally {
                Files.deleteIfExists(library);
                Files.deleteIfExists(dir.resolve("target.so"));
            }
            String path = Files.createFile(library).toString();
            Path alias = Files.createSymbolicLink(dir.resolve("alias"), dir);
            try { reject(dir, slot, key, alias.resolve("libtdjson.so").toString(), 123, hash); }
            finally { Files.deleteIfExists(alias); }
            reject(dir, slot, key, path, 0, hash);
            reject(dir, slot, key, path, 1L << 31, hash);
            reject(dir, slot, key, path, 123, "bad");
            reject(dir, slot, new byte[31], path, 123, hash);
            reject(dir, new UUID(0, 0), key, path, 123, hash);
            if (Bridge.keyCopy != null) throw new AssertionError();
            try (GoBridgeTransport transport = GoBridgeTransport.openTelegram(dir.toFile(), slot, key, path, 123, hash)) {
                Models.Account account = new PingVela(transport).listAccounts().get(0);
                if (!"Telegram".equals(account.source) || !slot.toString().equals(account.id)) throw new AssertionError();
            }
            if (Bridge.keyCopy == null || Bridge.keyCopy[0] != 0 || key[0] != 7) throw new AssertionError();
            try {
                GoBridgeTransport.openTelegram(dir.toFile(), slot, key, path, 124, hash);
                throw new AssertionError();
            } catch (PingVelaException e) {
                if (!"BRIDGE_ERROR".equals(e.code) || e.getCause() != null || Bridge.keyCopy[0] != 0)
                    throw new AssertionError();
            }
        } finally {
            Files.deleteIfExists(library);
            Files.deleteIfExists(dir);
        }
    }

    private static void reject(Path dir, UUID slot, byte[] key, String path, long apiId, String hash) throws IOException {
        try {
            GoBridgeTransport.openTelegram(dir.toFile(), slot, key, path, apiId, hash);
            throw new AssertionError("Invalid Telegram configuration accepted");
        } catch (IllegalArgumentException expected) {
            if (expected.getMessage().contains(hash)) throw new AssertionError();
        }
    }
}
