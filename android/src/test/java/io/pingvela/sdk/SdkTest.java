package io.pingvela.sdk;

import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.Collections;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicInteger;

public final class SdkTest {
    public static void main(String[] args) throws IOException {
        testProvider();
        testHttp();
        testExtended();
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
