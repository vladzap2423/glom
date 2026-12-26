package io.pingvela.sdk;

import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;

public final class SdkTest {
    public static void main(String[] args) throws IOException {
        testProvider();
        testHttp();
        testExtended();
        testChangeBatch();
        testChatsByKeys();
        GoBridgeTransportTest.run();
        DirectTransfersTest.run();
    }

    private static void testProvider() throws IOException {
        UUID id = UUID.fromString("123e4567-e89b-12d3-a456-426614174000");
        PingVela client = new PingVela((path, input) -> {
            switch (path) {
                case "accounts/list":
                    return Json.parse("[{\"id\":\"" + id + "\",\"source\":\"telegram\"}]");
                case "accounts/123e4567-e89b-12d3-a456-426614174000/markRead":
                    check(input.containsKey("lastId") && input.get("lastId") == null);
                    return Collections.singletonMap("ok", true);
                case "accounts/123e4567-e89b-12d3-a456-426614174000/auth":
                    check("begin".equals(input.get("op")));
                    return Json.parse("{\"step\":\"phone\",\"fields\":[{\"id\":\"phone\",\"label\":\"Телефон\"}]}");
                default:
                    throw new AssertionError(path);
            }
        });
        check(client.listAccounts().get(0).id.equals(id.toString()));
        client.account(id).markRead("chat", null, false);
        check(client.auth(id, PingVela.AuthOp.BEGIN, Collections.emptyMap()).fields.get(0).id.equals("phone"));
    }

    private static void testChangeBatch() throws IOException {
        UUID slot = UUID.randomUUID();
        PingVela api = new PingVela((path, request) -> {
            check(path.equals("accounts/" + slot + "/changes"));
            check(Integer.valueOf(0).equals(request.get("waitMs")));
            if (!request.containsKey("details")) {
                check("legacy".equals(request.get("since")));
                return PingVela.input("cursor", "b", "changed", true);
            }
            check(Boolean.TRUE.equals(request.get("details")));
            Map<String, Object> response = PingVela.input("cursor", "b", "changed", true, "reset", false);
            switch ((String) request.get("since")) {
                case "a": response.put("events", Arrays.asList(
                        PingVela.input("kind", "messages", "key", "k"), PingVela.input("kind", "connection"))); break;
                case "repeated": case "tooManyKeys": case "tooManyEvents":
                    String mode = (String) request.get("since");
                    int count = "tooManyEvents".equals(mode) ? 257 : 256;
                    List<Map<String, Object>> events = new ArrayList<>();
                    int unique = "tooManyKeys".equals(mode) ? 65 : 64;
                    String[] kinds = {"chat", "messages", "read", "draft"};
                    for (int i = 0; i < count; i++) {
                        events.add(PingVela.input("kind", kinds[i / 64 % kinds.length], "key", "key-" + (i % unique)));
                    }
                    response.put("events", events);
                    break;
                case "keys":
                    response.put("events", Arrays.asList(PingVela.input("kind", "messages", "key", "k"),
                            PingVela.input("kind", "read", "key", "k"), PingVela.input("kind", "chat", "key", "m")));
                    break;
                case "b": response.put("changed", false); break;
                case "legacy": response.remove("reset"); break;
                case "missing": break;
                case "reset": response.put("reset", true);
                    response.put("events", Collections.singletonList(PingVela.input("kind", "read", "key", "k"))); break;
                case "incomplete": response.put("events", Arrays.asList(
                        PingVela.input("kind", "chat", "key", "k"), PingVela.input("kind", "messages"))); break;
                default: throw new AssertionError();
            }
            return response;
        }).account(slot);
        check(api.changes("legacy", 0).changed);
        PingVela.ChangeBatch batch = api.changeBatch("a", 0);
        check(batch.cursor.equals("b") && batch.changed && !batch.reset && batch.events.size() == 2);
        check("messages".equals(batch.events.get(0).kind) && "k".equals(batch.events.get(0).key));
        check("connection".equals(batch.events.get(1).kind) && batch.events.get(1).key == null);
        check(batch.affectedChatKeys() == null);
        check(Arrays.asList("k", "m").equals(api.changeBatch("keys", 0).affectedChatKeys()));
        PingVela.ChangeBatch repeated = api.changeBatch("repeated", 0);
        check(repeated.events.size() == 256 && repeated.affectedChatKeys().size() == 64);
        check(api.changeBatch("tooManyKeys", 0).affectedChatKeys() == null);
        check(api.changeBatch("tooManyEvents", 0).affectedChatKeys() == null);
        PingVela.ChangeBatch idle = api.changeBatch("b", 0);
        check(idle.affectedChatKeys().isEmpty());
        check(!idle.changed && !idle.reset && idle.events.isEmpty());
        for (String since : Arrays.asList("legacy", "missing", "reset", "incomplete")) {
            PingVela.ChangeBatch full = api.changeBatch(since, 0);
            check(full.changed && full.reset && full.events.isEmpty() && full.affectedChatKeys() == null);
        }
        for (int invalid : new int[]{-1, 20001}) {
            try {
                api.changeBatch("a", invalid);
                throw new AssertionError();
            } catch (PingVelaException e) { check("INVALID_INPUT".equals(e.code)); }
        }
    }

    private static void testChatsByKeys() throws IOException {
        UUID slot = UUID.randomUUID();
        List<String> keys = new ArrayList<>();
        for (int n = 0; n < 64; n++) keys.add("room-" + n);
        PingVela api = new PingVela((path, input) -> {
            check(path.equals("accounts/" + slot + "/chats"));
            check(keys.equals(input.get("keys")) && Integer.valueOf(64).equals(input.get("take")));
            return Collections.singletonList(PingVela.input("key", "room-63", "source", "MAX",
                    "account", slot.toString(), "id", "63", "title", "Test", "hasGap", false));
        }).account(slot);
        check("room-63".equals(api.chatsByKeys(keys).get(0).key));
        keys.add("room-64");
        PingVela invalid = new PingVela((path, input) -> { throw new AssertionError(path); });
        List<List<String>> bad = Arrays.asList(null, Collections.emptyList(), Collections.singletonList(null),
                Collections.singletonList(""), Collections.singletonList("  "), Arrays.asList("k", "k"),
                Collections.singletonList(String.join("", Collections.nCopies(1025, "Я"))), keys);
        for (List<String> value : bad) {
            try {
                invalid.chatsByKeys(value);
                throw new AssertionError();
            } catch (PingVelaException e) { check("INVALID_INPUT".equals(e.code)); }
        }
        PingVela old = new PingVela((path, input) -> Collections.singletonList(PingVela.input(
                "key", "unrelated", "source", "MAX", "account", "a", "id", "2", "title", "Test", "hasGap", false)));
        try {
            old.chatsByKeys(Collections.singletonList("requested"));
            throw new AssertionError();
        } catch (PingVelaException e) { check("INVALID_RESPONSE".equals(e.code)); }
    }

    private static void testExtended() throws IOException {
        PingVela api = new PingVela((path, input) -> {
            switch (path) {
                case "accounts/devices": return Json.parse("[{\"id\":\"d\",\"name\":\"Phone\",\"account\":\"a\",\"writable\":true,\"expires\":123}]");
                case "accounts/issueDevice":
                    check(Boolean.TRUE.equals(input.get("writable")));
                    return Json.parse("{\"id\":\"d\",\"name\":\"Phone\",\"account\":\"a\",\"writable\":true,\"expires\":123,\"token\":\"secret\"}");
                case "accounts/revokeDevice":
                    check("d".equals(input.get("id")));
                    return Json.parse("{\"ok\":true}");
                case "messages":
                    check("sticker".equals(input.get("fileKind")));
                    return Json.parse("[]");
                case "send":
                    return Json.parse("{\"note\":\"ok\",\"id\":\"m\",\"receipt\":\"submitted\"}");
                case "accounts/people": return Json.parse("[{\"id\":\"p\",\"name\":\"N\",\"channels\":[{\"account\":\"a\",\"key\":\"k\"}]}]");
                case "enqueue":
                    check("r".equals(input.get("requestId")) && !input.containsKey("reply"));
                    return Json.parse("{\"requestId\":\"r\",\"key\":\"k\",\"text\":\"hi\",\"state\":\"queued\",\"createdAt\":1,\"updatedAt\":2}");
                case "command":
                    check("typing".equals(((Map<?, ?>)input.get("request")).get("op")));
                    return Json.parse("{\"note\":\"ok\"}");
                case "resolveQueued":
                    check(Boolean.FALSE.equals(input.get("delivered")));
                    return Json.parse("{\"requestId\":\"r\",\"key\":\"k\",\"text\":\"hi\",\"state\":\"cancelled\",\"createdAt\":1,\"updatedAt\":2}");
                default: throw new AssertionError(path);
            }
        });
        check(api.devices().get(0).id.equals("d"));
        check(api.issueDevice("Phone", "a", true, 123).token.equals("secret"));
        api.revokeDevice("d");
        check(api.messages("k", null, null, null, "sticker").isEmpty());
        check(api.sendWithReceipt("k", "hi", null).receipt.equals("submitted"));
        check(api.people().get(0).channels.get(0).key.equals("k"));
        check(api.enqueue("r", "k", "hi", null).state.equals("queued"));
        check(api.resolveQueued("r", false).state.equals("cancelled"));
        check(api.command("k", Command.typing()).equals("ok"));
    }

    private static void testHttp() throws IOException {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        AtomicInteger redirected = new AtomicInteger();
        server.createContext("/v1/send", exchange -> {
            byte[] request = new byte[1024];
            int count = 0;
            int next;
            while ((next = exchange.getRequestBody().read()) != -1) request[count++] = (byte) next;
            Map<?, ?> body = (Map<?, ?>) Json.parse(new String(request, 0, count, StandardCharsets.UTF_8));
            check("Привет 🚀".equals(body.get("text")));
            check("Bearer test-token".equals(exchange.getRequestHeaders().getFirst("Authorization")));
            byte[] result = "{\"data\":{\"note\":\"sent\"}}".getBytes(StandardCharsets.UTF_8);
            exchange.sendResponseHeaders(200, result.length);
            exchange.getResponseBody().write(result);
            exchange.close();
        });
        server.createContext("/v1/status", exchange -> {
            exchange.getResponseHeaders().set("Location", "/target");
            exchange.sendResponseHeaders(307, -1);
            exchange.close();
        });
        server.createContext("/target", exchange -> {
            redirected.incrementAndGet();
            exchange.sendResponseHeaders(200, -1);
            exchange.close();
        });
        server.start();
        try {
            PingVela client = new PingVela(new HttpTransport("http://127.0.0.1:" + server.getAddress().getPort(), "test-token"));
            check("sent".equals(client.send("chat", "Привет 🚀")));
            try {
                client.status();
                throw new AssertionError("Expected HTTP failure");
            } catch (PingVelaException error) {
                check(error.status == 307 && redirected.get() == 0);
            }
        } finally {
            server.stop(0);
        }
    }

    private static void check(boolean condition) {
        if (!condition) throw new AssertionError();
    }
}
