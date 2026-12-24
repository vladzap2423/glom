package io.pingvela.local;

import io.pingvela.sdk.Json;
import io.pingvela.sdk.Models.Message;
import io.pingvela.sdk.PingVela;
import io.pingvela.sdk.PingVelaException;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;

public final class TelegramTest {
    private static final UUID SLOT = UUID.fromString("123e4567-e89b-12d3-a456-426614174000");

    public static void main(String[] args) throws Exception {
        if (System.getenv("PV_TEST_URL") != null) {
            PingVela live = new PingVela(new io.pingvela.sdk.HttpTransport(System.getenv("PV_TEST_URL"),
                    System.getenv("PV_TEST_TOKEN")));
            UUID slot = UUID.fromString(live.listAccounts().get(0).id);
            check(live.auth(slot, PingVela.AuthOp.POLL, Collections.emptyMap()).step.equals("keys"));
            PingVela scoped = live.account(slot);
            Message row = scoped.messages(scoped.chats().get(0).key).get(0);
            check(row.body.equals("Привет 🌿") && row.time == 1700000000000L);
            PingVela.Change initial = scoped.changes(null, 0);
            check(initial.changed && !initial.cursor.isEmpty());
            PingVela.Change unchanged = scoped.changes(initial.cursor, 20);
            check(!unchanged.changed && unchanged.cursor.equals(initial.cursor));
            System.out.println("PINGVELA_INTEROP_OK");
        }
        PingVela api = new PingVela(new Telegram(SLOT, new FakeTd()));
        PingVela account = api.account(SLOT);
        check(api.listAccounts().get(0).id.equals(SLOT.toString()));
        check(api.auth(SLOT, PingVela.AuthOp.BEGIN, Collections.emptyMap()).canQr);
        check(api.auth(SLOT, PingVela.AuthOp.ANSWER, Collections.singletonMap("method", "qr")).qr.equals("tg://test"));
        String key = account.chats().get(0).key;
        check(account.capabilities(key).contains("typing"));
        check(!account.command(key,Collections.singletonMap("op","typing")).isEmpty());
        check(account.saveDraft(key,"Текст").equals("Текст") && account.draft(key).equals("Текст"));
        Map<String,Object> forward = new java.util.HashMap<>();
        forward.put("op","forward");
        forward.put("id","123");
        forward.put("to","telegram:"+UUID.randomUUID()+":-42");
        try {
            account.command(key,forward);
            throw new AssertionError("Wrong account");
        } catch (PingVelaException e) { check("CHAT_NOT_FOUND".equals(e.code)); }
        List<Message> messages = account.messages(key);
        check(messages.get(0).body.equals("hello"));
        check(messages.get(0).time == 2000 && account.chats().get(0).lastTime == 2000);
        check(messages.get(0).author.equals("Test User"));
        check(messages.get(0).cursor.row == 4294967300L);
        check(account.messages(key, messages.get(0).cursor, null, 2).isEmpty());
        check(account.search("hello").get(0).title.equals("Test chat"));
        check(account.send(key, "hello", messages.get(0).id).equals("Передано в очередь TDLib"));
        account.markRead(key, messages.get(0).id, true);
        check(!account.react(key, messages.get(0).id, "👍").isEmpty());
        try {
            account.messages("telegram:" + UUID.randomUUID() + ":-42");
            throw new AssertionError("Expected wrong-account key to fail");
        } catch (PingVelaException expected) {
            check(expected.code.equals("CHAT_NOT_FOUND"));
        }
        testMedia();
        testChanges();
    }

    private static void testChanges() throws Exception {
        ExecutorService threads = Executors.newFixedThreadPool(2);
        try (FakeTd td = new FakeTd(); FakeTd other = new FakeTd()) {
            PingVela api = new PingVela(new Telegram(SLOT, td)).account(SLOT);
            String key = api.chats().get(0).key;
            String initial = api.changes(null, 0).cursor;
            check(!api.changes(initial, 10).changed);
            check(new PingVela(new Telegram(SLOT, other)).changes(initial, 0).changed);
            check(ChangeFeed.affectsSdk("updateChatReadInbox"));
            check(ChangeFeed.affectsSdk("updateMessageInteractionInfo"));
            check(!ChangeFeed.affectsSdk("updateUserStatus"));
            check(!ChangeFeed.affectsSdk("updateFile"));

            td.watchEntered = new CountDownLatch(1);
            Future<PingVela.Change> waiting = threads.submit(() -> api.changes(initial, 20_000));
            check(td.watchEntered.await(2, TimeUnit.SECONDS));
            Future<?> mutation = threads.submit(() -> {
                api.markRead(key, "4294967300", false);
                return null;
            });
            mutation.get(2, TimeUnit.SECONDS);
            PingVela.Change changed = waiting.get(2, TimeUnit.SECONDS);
            check(changed.changed && !changed.cursor.equals(initial));

            td.watchEntered = new CountDownLatch(1);
            Future<PingVela.Change> closing = threads.submit(() -> api.changes(changed.cursor, 20_000));
            check(td.watchEntered.await(2, TimeUnit.SECONDS));
            td.close();
            try {
                closing.get(2, TimeUnit.SECONDS);
                throw new AssertionError("Expected close to wake the watcher");
            } catch (ExecutionException expected) {
                check(expected.getCause() instanceof PingVelaException
                        && ((PingVelaException) expected.getCause()).code.equals("WATCH_CLOSED"));
            }
        } finally {
            threads.shutdownNow();
        }
    }

    private static void testMedia() throws IOException {
        Path root = Files.createTempDirectory("pingvela-media-");
        Path downloads = Files.createDirectory(root.resolve("download"));
        Path spool = Files.createDirectory(root.resolve("upload"));
        byte[] image = {1, 2, 3};
        Path imagePath = Files.write(downloads.resolve("photo.jpg"), image);
        FakeTd td = new FakeTd();
        td.mediaPath = imagePath;
        PingVela api = new PingVela(new Telegram(SLOT, td, downloads.toFile(), spool.toFile()));
        String key = api.chats().get(0).key;
        try {
            check(Arrays.equals(api.avatarBytes(key), image));
            check(Arrays.equals(api.downloadBytes(key, "4294967300", 0), image));
            Message message = api.messages(key).get(0);
            check(message.files.get(0).mimeType.equals("image/jpeg"));
            api.uploadBytes(key, "photo.jpg", image, "caption", null, "photo", null);
            check("inputMessagePhoto".equals(td.uploadType));
            api.uploadBytes(key, "audio.mp3", image, null, null, "audio", 7);
            check("inputMessageAudio".equals(td.uploadType));
            byte[] opus = new byte[47];
            System.arraycopy(new byte[]{'O','g','g','S',0,2}, 0, opus, 0, 6);
            opus[26] = 1;
            opus[27] = 19;
            opus[36] = 1;
            opus[37] = 1;
            System.arraycopy(new byte[]{'O','p','u','s','H','e','a','d'}, 0, opus, 28, 8);
            api.uploadBytes(key, "voice.ogg", opus, null, null, "voice", 1);
            check("inputMessageVoiceNote".equals(td.uploadType));
            api.uploadBytes(key, "file.bin", image, null, null, "document", null);
            check("inputMessageDocument".equals(td.uploadType));
            api.uploadBytes(key, "video.mp4", image, null, null, "video", 1);
            check("inputMessageVideo".equals(td.uploadType));
            try (java.nio.file.DirectoryStream<Path> entries = Files.newDirectoryStream(spool)) {
                check(!entries.iterator().hasNext());
            }
            td.mediaPath = root.resolve("outside.jpg");
            Files.write(td.mediaPath, image);
            try {
                api.avatarBytes(key);
                throw new AssertionError("Expected out-of-directory file to fail");
            } catch (PingVelaException expected) {
                check(expected.code.equals("INVALID_MEDIA_PATH"));
            }
            Files.delete(td.mediaPath);
            try {
                api.uploadBytes(key, "../photo.jpg", image, null, null, "photo", null);
                throw new AssertionError("Expected a traversal name to fail");
            } catch (PingVelaException expected) {
                check(expected.code.equals("INVALID_MEDIA_NAME"));
            }
        } finally {
            Files.delete(imagePath);
            Files.delete(downloads);
            Files.delete(spool);
            Files.delete(root);
        }
    }

    private static void check(boolean condition) {
        if (!condition) throw new AssertionError();
    }

    private static final class FakeTd implements Td {
        private final ChangeFeed feed = new ChangeFeed();
        private CountDownLatch watchEntered;
        private boolean qr;
        private Path mediaPath;
        private String uploadType;

        @Override public Map<String, Object> call(Map<String, Object> request) {
            String message = "{\"id\":4294967300,\"chat_id\":-42,\"date\":2," +
                    "\"content\":{\"text\":{\"text\":\"hello\"}}," +
                    "\"sender_id\":{\"@type\":\"messageSenderUser\",\"user_id\":1}}";
            if (mediaPath != null) {
                message = message.replace("{\"text\":{\"text\":\"hello\"}}",
                        "{\"@type\":\"messagePhoto\",\"photo\":{\"sizes\":[{\"width\":1,"
                        + "\"height\":1,\"photo\":{\"id\":7,\"size\":3}}]}}");
            }
            switch ((String) request.get("@type")) {
                case "getAuthorizationState":
                    return parse(qr ? "{\"@type\":\"authorizationStateWaitOtherDeviceConfirmation\",\"link\":\"tg://test\"}"
                            : "{\"@type\":\"authorizationStateWaitPhoneNumber\"}");
                case "requestQrCodeAuthentication":
                    qr = true;
                    return parse("{\"@type\":\"ok\"}");
                case "loadChats": return parse("{\"@type\":\"error\",\"code\":404}");
                case "getChats": return parse("{\"@type\":\"chats\",\"chat_ids\":[-42]}");
                case "getChat": return parse("{\"@type\":\"chat\",\"id\":-42,\"title\":\"Test chat\",\"photo\":{\"small\":{\"id\":7}},\"last_message\":" + message + "}");
                case "getUser":
                    return parse("{\"@type\":\"user\",\"first_name\":\"Test\",\"last_name\":\"User\"}");
                case "getMessage": return parse("{\"@type\":\"message\"," + message.substring(1));
                case "downloadFile":
                    check(Long.valueOf(7).equals(request.get("file_id")));
                    return parse("{\"@type\":\"file\",\"local\":{\"is_downloading_completed\":true,\"path\":"
                            + Json.encode(mediaPath.toString()) + "}}");
                case "searchMessages":
                case "getChatHistory":
                    return parse("{\"@type\":\"messages\",\"messages\":[" + message + "]}");
                case "sendMessage":
                    if (mediaPath != null) {
                        Map<?, ?> content = (Map<?, ?>) request.get("input_message_content");
                        uploadType = (String) content.get("@type");
                        String field = uploadType.substring("inputMessage".length()).toLowerCase(java.util.Locale.ROOT);
                        if ("voicenote".equals(field)) field = "voice_note";
                        Map<?, ?> file = (Map<?, ?>) ((Map<?, ?>) content.get(field)).get(field);
                        check(Files.isRegularFile(java.nio.file.Paths.get((String) file.get("path"))));
                        return parse("{\"@type\":\"message\"}");
                    }
                    check(Long.valueOf(4294967300L).equals(((Map<?, ?>) request.get("reply_to")).get("message_id")));
                    return parse("{\"@type\":\"message\",\"sending_state\":{\"@type\":\"messageSendingStatePending\"}}");
                case "sendChatAction":
                    check("chatActionTyping".equals(((Map<?,?>)request.get("action")).get("@type")));
                    return parse("{\"@type\":\"ok\"}");
                case "viewMessages":
                    check(Collections.singletonList(4294967300L).equals(request.get("message_ids")));
                    return parse("{\"@type\":\"ok\"}");
                case "addMessageReaction":
                    check("👍".equals(((Map<?, ?>) request.get("reaction_type")).get("emoji")));
                    return parse("{\"@type\":\"ok\"}");
                default: throw new AssertionError(request);
            }
        }

        @SuppressWarnings("unchecked")
        private static Map<String, Object> parse(String json) {
            return (Map<String, Object>) Json.parse(json);
        }

        @Override public Map<String, Object> changes(String since, int waitMs) throws IOException {
            if (watchEntered != null) watchEntered.countDown();
            return feed.changes(since, waitMs);
        }

        @Override public void localChange() { feed.publish(); }

        @Override public void close() { feed.close(); }
    }
}
