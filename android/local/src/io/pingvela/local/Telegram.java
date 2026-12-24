package io.pingvela.local;

import io.pingvela.sdk.PingVela;
import io.pingvela.sdk.PingVelaException;
import io.pingvela.sdk.Transport;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/** A single Telegram session. The host owns the lifetime of the TDLib client. */
public final class Telegram implements Transport {
    private final String slot;
    private final String prefix;
    private final Td td;
    private final Path downloadRoot;
    private final Path uploadRoot;
    private final Map<Long,String> drafts = new LinkedHashMap<>();
    private final Map<Long, Long> read = new LinkedHashMap<>();

    public Telegram(UUID slot, Td td) {
        this(slot, td, td instanceof NativeTd ? ((NativeTd) td).files : null,
                td instanceof NativeTd ? ((NativeTd) td).uploads : null);
    }

    /** The caller supplies private directories for this slot when injecting a TDLib client. */
    public Telegram(UUID slot, Td td, File downloadRoot, File uploadRoot) {
        this.downloadRoot = downloadRoot == null ? null : downloadRoot.toPath().toAbsolutePath().normalize();
        this.uploadRoot = uploadRoot == null ? null : uploadRoot.toPath().toAbsolutePath().normalize();
        this.slot = slot.toString();
        this.prefix = "telegram:" + slot + ":";
        this.td = java.util.Objects.requireNonNull(td);
    }

    @Override public Object request(String path, Map<String, Object> input) throws IOException {
        if (path.equals("accounts/list")) return singleton(obj("id", slot, "source", "Telegram"));
        if (path.equals("accounts/create")) throw error("UNSUPPORTED_OPERATION");
        if (path.startsWith("accounts/")) {
            String scope = "accounts/" + slot + "/";
            if (!path.startsWith(scope)) throw error("ACCOUNT_NOT_FOUND");
            path = path.substring(scope.length());
        }
        if (path.equals("changes")) {
            Object since = input.get("since");
            Long wait = input.containsKey("waitMs") ? normalizedInteger(input.get("waitMs")) : Long.valueOf(0);
            if ((since != null && (!(since instanceof String) || ((String) since).length() > 160))
                    || wait == null || wait < 0 || wait > 20_000) throw error("INVALID_INPUT");
            return td.changes((String) since, wait.intValue());
        }
        return requestSerialized(path, input);
    }

    private synchronized Object requestSerialized(String path, Map<String, Object> input) throws IOException {
        switch (path) {
            case "auth": return auth(input);
            case "remove": throw error("UNSUPPORTED_OPERATION");
            case "status":
                return singleton(obj("source", "Telegram", "label", type(state()), "time", null));
            case "chats": return chats(input);
            case "messages": return messages(input);
            case "search": return search(input);
            case "capabilities":
                chatId(input);
                return java.util.Arrays.asList("edit","deleteMessage","pin","forward","typing","sendLocation","sendContact");
            case "command": return command(chatId(input), map(input.get("request")));
            case "draft": return obj("text", drafts.getOrDefault(chatId(input),""));
            case "saveDraft":
                long id = chatId(input);
                if (!(input.get("text") instanceof String)) throw error("INVALID_INPUT");
                String body = string(input.get("text"));
                if (body.length()>4000) throw error("INVALID_INPUT");
                String previous = drafts.getOrDefault(id,"");
                if (body.isEmpty()) drafts.remove(id); else drafts.put(id,body);
                if (!body.equals(previous)) td.localChange();
                return obj("text",body);
            case "send": return send(input);
            case "markRead": return markRead(input);
            case "react": return react(input);
            case "avatar": return avatar(input);
            case "download": return download(input);
            case "upload": return upload(input);
            default: throw error("UNSUPPORTED_OPERATION");
        }
    }

    private Map<String, Object> auth(Map<String, Object> input) throws IOException {
        String op = required(input, "op");
        Map<?, ?> fields = map(input.get("fields"));
        Map<String, Object> state = state();
        if (op.equals("forget")) {
            call("logOut");
            drafts.clear();
            read.clear();
            return obj("wait", true);
        }
        if (op.equals("begin") || op.equals("answer")) {
            String status = type(state);
            if ("qr".equals(fields.get("method")) && status.equals("authorizationStateWaitPhoneNumber")) {
                call("requestQrCodeAuthentication", "other_user_ids", Collections.emptyList());
                state = state();
            } else if (op.equals("answer")) {
                switch (status) {
                    case "authorizationStateWaitPhoneNumber":
                        call("setAuthenticationPhoneNumber", "phone_number", required(fields, "phone"));
                        break;
                    case "authorizationStateWaitEmailAddress":
                        call("setAuthenticationEmailAddress", "email_address", required(fields, "email"));
                        break;
                    case "authorizationStateWaitEmailCode":
                        call("checkAuthenticationEmailCode", "code",
                                typed("emailAddressAuthenticationCode", "code", required(fields, "code")));
                        break;
                    case "authorizationStateWaitCode":
                        call("checkAuthenticationCode", "code", required(fields, "code"));
                        break;
                    case "authorizationStateWaitPassword":
                        call("checkAuthenticationPassword", "password", required(fields, "password"));
                        break;
                    default: throw error("UNSUPPORTED_AUTH_STATE");
                }
                state = state();
            }
        } else if (!op.equals("poll")) {
            throw error("INVALID_INPUT");
        }
        switch (type(state)) {
            case "authorizationStateWaitPhoneNumber": return prompt("phone", "Номер телефона", true);
            case "authorizationStateWaitEmailAddress": return prompt("email", "Электронная почта", false);
            case "authorizationStateWaitEmailCode":
            case "authorizationStateWaitCode": return prompt("code", "Код", false);
            case "authorizationStateWaitPassword": return prompt("password", "Пароль", false);
            case "authorizationStateWaitOtherDeviceConfirmation":
                return obj("step", "qr", "qr", required(state, "link"), "wait", true);
            case "authorizationStateReady": return obj("step", "ready", "note", "Telegram подключён");
            case "authorizationStateWaitTdlibParameters":
            case "authorizationStateLoggingOut":
            case "authorizationStateClosing": return obj("wait", true);
            default: return obj("error", type(state));
        }
    }

    private Map<String, Object> state() throws IOException {
        return call("getAuthorizationState");
    }

    private static Map<String, Object> prompt(String id, String label, boolean canQr) {
        return obj("step", id, "canQr", canQr, "fields", singleton(obj("id", id, "label", label)));
    }

    private List<Object> chats(Map<String, Object> input) throws IOException {
        Object source = input.get("source");
        if (source != null && !"Telegram".equalsIgnoreCase(String.valueOf(source))) return Collections.emptyList();
        boolean onlyUnread = Boolean.TRUE.equals(input.get("unread"));
        long offset = number(input.get("offset"), 0);
        int take = limit(input);
        if (offset < 0 || offset > Integer.MAX_VALUE - take) throw error("INVALID_INPUT");
        int count = onlyUnread ? Math.max(250, (int)offset + take) : (int)offset + take;
        Object query = input.get("query");
        Map<String, Object> result = query == null || "".equals(query)
                ? call("getChats", "chat_list", typed("chatListMain"), "limit", count)
                : call("searchChats", "query", required(input, "query"), "limit", count);
        if (query == null || "".equals(query)) {
            while (list(result.get("chat_ids")).size() < count) {
                try {
                    call("loadChats", "chat_list", typed("chatListMain"), "limit", Math.min(100, count));
                } catch (IOException error) {
                    if ("TD_ERROR_404".equals(error.getMessage()) || "TDLIB_404".equals(error.getMessage())) break;
                    throw error;
                }
                Map<String, Object> next = call("getChats", "chat_list", typed("chatListMain"), "limit", count);
                if (list(next.get("chat_ids")).size() <= list(result.get("chat_ids")).size()) break;
                result = next;
            }
        }
        List<Object> chats = new ArrayList<>();
        for (Object id : list(result.get("chat_ids"))) {
            long chatId = number(id, 0);
            Map<String, Object> chat = getChat(chatId);
            Map<?, ?> last = map(chat.get("last_message"));
            long unread = number(chat.get("unread_count"), 0);
            if (Long.valueOf(number(last.get("id"), 0)).equals(read.get(chatId))) unread = 0;
            if (onlyUnread && unread == 0) continue;
            if (offset > 0) { offset--; continue; }
            chats.add(obj("key", key(chatId), "source", "Telegram", "account", slot, "id", Long.toString(chatId),
                    "title", string(chat.get("title")), "nickname", null, "unread", unread,
                    "hasGap", false, "lastId", last.isEmpty() ? null : Long.toString(number(last.get("id"), 0)),
                    "lastTime", last.isEmpty() ? null : number(last.get("date"), 0) * 1000, "preview", last.isEmpty() ? null : body(last)));
            if (chats.size() == take) break;
        }
        return chats;
    }

    private List<Object> messages(Map<String, Object> input) throws IOException {
        long chatId = chatId(input);
        if (input.containsKey("fileKind")) throw error("UNSUPPORTED_OPTION");
        long before = number(map(input.get("before")).get("row"), 0);
        int take = limit(input);
        int fetch = before == 0 ? take : Math.min(take + 1, 100);
        Object query = input.get("query");
        Map<String, Object> response = query == null || "".equals(query)
                ? call("getChatHistory", "chat_id", chatId, "from_message_id", before,
                        "offset", 0, "limit", fetch, "only_local", false)
                : call("searchChatMessages", "chat_id", chatId, "query", required(input, "query"),
                        "from_message_id", before, "offset", 0, "limit", fetch);
        List<Object> messages = new ArrayList<>();
        Map<String, String> authors = new LinkedHashMap<>();
        for (Object item : list(response.get("messages"))) {
            Map<?, ?> message = map(item);
            if (message.isEmpty()) continue;
            if (before != 0 && number(message.get("id"), 0) >= before) continue;
            messages.add(message(chatId, message, authors));
            if (messages.size() == take) break;
        }
        return messages;
    }

    private List<Object> search(Map<String, Object> input) throws IOException {
        Map<String, Object> response = call("searchMessages", "query", required(input, "query"), "limit", limit(input),
                "offset", "");
        List<Object> matches = new ArrayList<>();
        Map<Long, String> titles = new LinkedHashMap<>();
        Map<String, String> authors = new LinkedHashMap<>();
        for (Object item : list(response.get("messages"))) {
            Map<?, ?> message = map(item);
            long id = number(message.get("chat_id"), 0);
            if (!titles.containsKey(id)) titles.put(id, string(getChat(id).get("title")));
            matches.add(obj("key", key(id), "id", Long.toString(number(message.get("id"), 0)),
                    "time", number(message.get("date"), 0) * 1000, "author", author(message, authors), "body", body(message),
                    "source", "Telegram", "account", slot, "title", titles.get(id)));
        }
        return matches;
    }

    private static double coordinate(Object value, double max) throws IOException {
        if (!(value instanceof Number)) throw error("INVALID_INPUT");
        double n = ((Number)value).doubleValue();
        if (!Double.isFinite(n) || Math.abs(n)>max) throw error("INVALID_INPUT");
        return n;
    }

    private Map<String,Object> command(long chat, Map<?,?> p) throws IOException {
        String op = required(p,"op");
        Map<String,Object> result;
        switch (op) {
            case "pin":
                result = call("pinChatMessage","chat_id",chat,"message_id",parseId(p.get("id")),
                    "disable_notification",true,"only_for_self",false);
                break;
            case "typing":
                result = call("sendChatAction","chat_id",chat,"action",typed("chatActionTyping"));
                break;
            case "deleteMessage":
                result = call("deleteMessages","chat_id",chat,"message_ids",singleton(parseId(p.get("id"))),"revoke",true);
                break;
            case "edit":
                long mid = parseId(p.get("id"));
                String text = required(p,"text");
                if (text.trim().isEmpty() || text.length()>4000) throw error("INVALID_INPUT");
                result = call("editMessageText","chat_id",chat,"message_id",mid,"input_message_content",
                    typed("inputMessageText","text",typed("formattedText","text",text)));
                if (number(result.get("id"),0)!=mid || number(result.get("chat_id"),0)!=chat)
                    throw error("INVALID_TDLIB_RESPONSE");
                return obj("note","Изменено");
            case "forward":
                long to = chatId(obj("key",required(p,"to")));
                result = call("forwardMessages","chat_id",to,"from_chat_id",chat,
                    "message_ids",singleton(parseId(p.get("id"))));
                List<?> sent = list(result.get("messages"));
                if (sent.size()!=1) throw error("TD_SEND_FAILED");
                return submitted(to,map(sent.get(0)));
            case "sendLocation":
                return submitted(chat,call("sendMessage","chat_id",chat,"input_message_content",
                    typed("inputMessageLocation","location",typed("location",
                        "latitude",coordinate(p.get("latitude"),90),"longitude",coordinate(p.get("longitude"),180)))));
            case "sendContact":
                String name = required(p,"name"), phone = required(p,"phone");
                if (name.length()>128 || name.trim().isEmpty() || !phone.matches("[+]?[0-9]{3,15}"))
                    throw error("INVALID_INPUT");
                return submitted(chat,call("sendMessage","chat_id",chat,"input_message_content",
                    typed("inputMessageContact","contact",typed("contact","first_name",name,"phone_number",phone))));
            default: throw error("UNSUPPORTED_OPERATION");
        }
        if (!"ok".equals(type(result))) throw error("INVALID_TDLIB_RESPONSE");
        return obj("note","Telegram принял команду");
    }

    private static Map<String,Object> submitted(long chat, Map<?,?> message) throws IOException {
        if (number(message.get("chat_id"),0)!=chat || number(message.get("id"),0)==0 ||
            "messageSendingStateFailed".equals(type(map(message.get("sending_state"))))) throw error("TD_SEND_FAILED");
        return obj("note",message.get("sending_state")==null ? "Отправлено" : "Передано в очередь TDLib");
    }

    private Map<String, Object> send(Map<String, Object> input) throws IOException {
        long chatId = chatId(input);
        String text = required(input, "text");
        if (text.trim().isEmpty() || text.length() > 4000) throw error("INVALID_INPUT");
        Object reply = input.get("reply");
        Map<String, Object> sent = call("sendMessage", "chat_id", chatId,
                "reply_to", reply == null ? null : typed("inputMessageReplyToMessage", "message_id", parseId(reply)),
                "input_message_content", typed("inputMessageText", "text", typed("formattedText", "text", text)));
        if ("messageSendingStateFailed".equals(type(map(sent.get("sending_state"))))) throw error("TD_SEND_FAILED");
        return obj("note", sent.get("sending_state") == null ? "Отправлено" : "Передано в очередь TDLib");
    }

    private Map<String, Object> markRead(Map<String, Object> input) throws IOException {
        long chatId = chatId(input);
        Object last = input.get("lastId");
        Object current = map(getChat(chatId).get("last_message")).get("id");
        if (!java.util.Objects.equals(last, current == null ? null : current.toString())) throw error("CHANGED_CHAT");
        if (last != null && Boolean.TRUE.equals(input.get("remote"))) {
            call("viewMessages", "chat_id", chatId, "message_ids", singleton(parseId(last)),
                    "source", typed("messageSourceChatHistory"), "force_read", true);
        }
        if (last != null) {
            long messageId = parseId(last);
            Long previous = read.put(chatId, messageId);
            if (previous == null || previous != messageId) td.localChange();
        }
        return obj("ok", true);
    }

    private Map<String, Object> react(Map<String, Object> input) throws IOException {
        call("addMessageReaction", "chat_id", chatId(input), "message_id", parseId(input.get("id")),
                "reaction_type", typed("reactionTypeEmoji", "emoji", required(input, "emoji")),
                "is_big", false, "update_recent_reactions", true);
        return obj("note", "Реакция добавлена");
    }

    private Map<String, Object> message(long chatId, Map<?, ?> value, Map<String, String> authors) throws IOException {
        long id = number(value.get("id"), 0);
        long time = number(value.get("date"), 0) * 1000;
        Map<?, ?> reply = map(value.get("reply_to"));
        Object replyId = reply.get("message_id");
        List<Object> reactions = new ArrayList<>();
        for (Object item : list(map(map(value.get("interaction_info")).get("reactions")).get("reactions"))) {
            Map<?, ?> reaction = map(item);
            Object emoji = map(reaction.get("type")).get("emoji");
            if (emoji instanceof String)
                reactions.add(obj("emoji", emoji, "count", number(reaction.get("total_count"), 0)));
        }
        return obj("key", key(chatId), "id", Long.toString(id), "time", time, "author", author(value, authors),
                "body", body(value), "cursor", obj("t", time, "row", id), "files", files(value),
                "reply", replyId == null ? null : Long.toString(number(replyId, 0)), "reactions", reactions);
    }

    private Map<String, Object> avatar(Map<String, Object> input) throws IOException {
        Map<?, ?> photo = map(getChat(chatId(input)).get("photo"));
        return downloadFile(map(photo.get("small")));
    }

    private Map<String, Object> download(Map<String, Object> input) throws IOException {
        long chatId = chatId(input);
        Long index = input.containsKey("index") ? normalizedInteger(input.get("index")) : Long.valueOf(0);
        if (index == null || (index != 0 && index != -1)) throw error("ATTACHMENT_NOT_FOUND");
        long id = parseId(input.get("id"));
        Map<?, ?> message = call("getMessage", "chat_id", chatId, "message_id", id);
        return downloadFile(mediaFile(map(message.get("content"))));
    }

    private Map<String, Object> downloadFile(Map<?, ?> descriptor) throws IOException {
        if (downloadRoot == null) throw error("MEDIA_STORAGE_UNAVAILABLE");
        long id = number(descriptor.get("id"), 0);
        if (id <= 0) throw error("ATTACHMENT_NOT_FOUND");
        long size = number(descriptor.get("size"), 0);
        if (size > PingVela.MAX_MEDIA_BYTES || number(descriptor.get("expected_size"), 0) > PingVela.MAX_MEDIA_BYTES)
            throw error("INVALID_MEDIA");
        Map<String, Object> file = call("downloadFile", "file_id", id, "offset", 0,
                "limit", PingVela.MAX_MEDIA_BYTES + 1, "priority", 16, "synchronous", true);
        if (number(file.get("size"), 0) > PingVela.MAX_MEDIA_BYTES) throw error("INVALID_MEDIA");
        Map<?, ?> local = map(file.get("local"));
        if (!Boolean.TRUE.equals(local.get("is_downloading_completed"))) throw error("MEDIA_INCOMPLETE");
        Path root = downloadRoot.toRealPath();
        Path path = new File(required(local, "path")).toPath().toRealPath();
        if (!path.startsWith(root) || !Files.isRegularFile(path, LinkOption.NOFOLLOW_LINKS))
            throw error("INVALID_MEDIA_PATH");
        try (InputStream stream = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS);
                ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int count;
            while ((count = stream.read(buffer)) != -1) {
                if (count > PingVela.MAX_MEDIA_BYTES - bytes.size()) throw error("INVALID_MEDIA");
                bytes.write(buffer, 0, count);
            }
            return obj("base64", java.util.Base64.getEncoder().encodeToString(bytes.toByteArray()));
        }
    }

    private Map<String, Object> upload(Map<String, Object> input) throws IOException {
        long id = chatId(input);
        if (uploadRoot == null) throw error("MEDIA_STORAGE_UNAVAILABLE");
        String name = required(input, "name");
        if (name.length() > 180 || !new File(name).getName().equals(name) || name.contains("\\")
                || name.matches("(?s).*[<>:\"|?*\\p{Cntrl}].*") || name.equals(".") || name.equals("..")
                || name.endsWith(".") || name.endsWith(" "))
            throw error("INVALID_MEDIA_NAME");
        byte[] bytes = PingVela.decodeMedia(required(input, "base64"));
        if (bytes.length == 0) throw error("INVALID_MEDIA");
        String kind = input.containsKey("kind") ? required(input, "kind") : "document";
        Long duration = input.containsKey("duration") ? normalizedInteger(input.get("duration")) : Long.valueOf(0);
        if (duration == null || duration < 0 || duration > 86_400) throw error("INVALID_INPUT");
        if (kind.equals("voice") && (duration == 0 || !isOggOpus(bytes))) throw error("INVALID_VOICE");
        if (!kind.equals("photo") && !kind.equals("document") && !kind.equals("audio")
                && !kind.equals("voice") && !kind.equals("video")) throw error("UNSUPPORTED_MEDIA_KIND");
        Object reply = input.get("reply");
        Map<String, Object> replyTo = reply == null ? null
                : typed("inputMessageReplyToMessage", "message_id", parseId(reply));

        Files.createDirectories(uploadRoot);
        Path root = uploadRoot.toRealPath();
        checkUploadCapacity(root, bytes.length);
        Path batch = Files.createTempDirectory(root, "media-");
        Path path = batch.resolve(name);
        boolean handedOff = false;
        try {
            Files.write(path, bytes, java.nio.file.StandardOpenOption.CREATE_NEW,
                    java.nio.file.StandardOpenOption.WRITE);
            Map<String, Object> media = typedMedia(kind, typed("inputFileLocal", "path", path.toString()),
                    duration, string(input.get("caption")));
            handedOff = true;
            Map<String, Object> sent = call("sendMessage", "chat_id", id, "reply_to", replyTo,
                    "input_message_content", media);
            Object sending = sent.get("sending_state");
            if (sending == null) releaseUpload(path);
            if ("messageSendingStateFailed".equals(type(map(sending)))) throw error("TD_SEND_FAILED");
            return obj("note", sending == null ? "Отправлено" : "Передано в очередь TDLib");
        } finally {
            if (!handedOff) releaseUpload(path);
        }
    }

    private static void checkUploadCapacity(Path root, int incoming) throws IOException {
        long used = 0;
        try (java.nio.file.DirectoryStream<Path> batches = Files.newDirectoryStream(root, "media-*")) {
            for (Path batch : batches) {
                if (!Files.isDirectory(batch, LinkOption.NOFOLLOW_LINKS)) continue;
                try (java.nio.file.DirectoryStream<Path> files = Files.newDirectoryStream(batch)) {
                    for (Path file : files) {
                        if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) continue;
                        try {
                            used += Files.size(file);
                        } catch (java.nio.file.NoSuchFileException ignored) {
                            // TDLib completed uploading this file while the spool was scanned.
                        }
                    }
                }
            }
        }
        if (used + incoming > 4L * PingVela.MAX_MEDIA_BYTES) throw error("MEDIA_STORAGE_FULL");
    }

    static void releaseUpload(Path file) {
        try {
            Files.deleteIfExists(file);
            Files.deleteIfExists(file.getParent());
        } catch (IOException ignored) {
            // Leave an undeletable file inside the bounded spool.
        }
    }

    private static boolean isOggOpus(byte[] bytes) {
        if (bytes.length < 36 || bytes[0] != 'O' || bytes[1] != 'g' || bytes[2] != 'g' || bytes[3] != 'S'
                || bytes[4] != 0 || (bytes[5] & 2) == 0) return false;
        int offset = 27 + (bytes[26] & 0xff);
        byte[] signature = {'O', 'p', 'u', 's', 'H', 'e', 'a', 'd'};
        if (offset > bytes.length - 19 || bytes[offset + 9] != 1 || offset == 27 || (bytes[27] & 0xff) < 19) return false;
        for (int i = 0; i < signature.length; i++) {
            if (bytes[offset + i] != signature[i]) return false;
        }
        return true;
    }

    private static Map<String, Object> typedMedia(String kind, Object file, long duration, String caption) {
        Map<String, Object> formatted = typed("formattedText", "text", caption);
        switch (kind) {
            case "photo": return typed("inputMessagePhoto", "photo", typed("inputPhoto", "photo", file),
                    "caption", formatted);
            case "audio": return typed("inputMessageAudio", "audio", typed("inputAudio", "audio", file,
                    "duration", duration), "caption", formatted);
            case "voice": return typed("inputMessageVoiceNote", "voice_note",
                    typed("inputVoiceNote", "voice_note", file, "duration", duration), "caption", formatted);
            case "video": return typed("inputMessageVideo", "video", typed("inputVideo", "video", file,
                    "duration", duration), "caption", formatted);
            default: return typed("inputMessageDocument", "document", typed("inputDocument", "document", file),
                    "caption", formatted);
        }
    }

    private static List<Object> files(Map<?, ?> value) {
        Map<?, ?> content = map(value.get("content"));
        String field = mediaField(content);
        if (field == null) return Collections.emptyList();
        Map<?, ?> media = map(content.get(field));
        String kind = "voice_note".equals(field) ? "voice" : "animation".equals(field) ? "video" : field;
        Object mime = media.get("mime_type");
        if ("photo".equals(kind)) mime = "image/jpeg";
        return singleton(obj("index", 0, "kind", kind, "name", string(media.get("file_name")),
                "size", mediaFile(content).get("size"), "duration", number(media.get("duration"), 0),
                "mimeType", mime));
    }

    private static Map<?, ?> mediaFile(Map<?, ?> content) {
        String field = mediaField(content);
        if (field == null) return Collections.emptyMap();
        Map<?, ?> media = map(content.get(field));
        if ("photo".equals(field)) {
            Map<?, ?> largest = Collections.emptyMap();
            long area = 0;
            for (Object value : list(media.get("sizes"))) {
                Map<?, ?> size = map(value);
                Map<?, ?> file = map(size.get("photo"));
                long candidate = number(size.get("width"), 0) * number(size.get("height"), 0);
                if (candidate >= area && !file.isEmpty()
                        && number(file.get("size"), 0) <= PingVela.MAX_MEDIA_BYTES) {
                    largest = file;
                    area = candidate;
                }
            }
            return largest;
        }
        return map(media.get("voice_note".equals(field) ? "voice" : field));
    }

    private static String mediaField(Map<?, ?> content) {
        switch (type(content)) {
            case "messageAnimation": return "animation";
            case "messageDocument": return "document";
            case "messageAudio": return "audio";
            case "messageVoiceNote": return "voice_note";
            case "messageVideo": return "video";
            case "messageSticker": return "sticker";
            case "messagePhoto": return "photo";
            default: return null;
        }
    }

    private static Long normalizedInteger(Object value) {
        if (!(value instanceof Number)) return null;
        Number number = (Number) value;
        long converted = number.longValue();
        return number.doubleValue() == converted ? converted : null;
    }

    private String author(Map<?, ?> message, Map<String, String> authors) throws IOException {
        Map<?, ?> sender = map(message.get("sender_id"));
        String type = type(sender);
        if (!type.equals("messageSenderUser") && !type.equals("messageSenderChat"))
            return string(message.get("author_signature"));
        String key = type + ":" + sender.get(type.equals("messageSenderUser") ? "user_id" : "chat_id");
        String name = authors.get(key);
        if (name == null) {
            name = resolveAuthor(sender);
            authors.put(key, name);
        }
        return name;
    }

    private String resolveAuthor(Map<?, ?> sender) throws IOException {
        if ("messageSenderUser".equals(type(sender))) {
            Map<String, Object> user = call("getUser", "user_id", number(sender.get("user_id"), 0));
            String name = (string(user.get("first_name")) + " " + string(user.get("last_name"))).trim();
            if (!name.isEmpty()) return name;
            List<?> usernames = list(map(user.get("usernames")).get("active_usernames"));
            return usernames.isEmpty() ? "Telegram " + sender.get("user_id") : "@" + usernames.get(0);
        }
        return string(getChat(number(sender.get("chat_id"), 0)).get("title"));
    }

    private static String body(Map<?, ?> message) {
        Map<?, ?> content = map(message.get("content"));
        Object formatted = content.containsKey("text") ? content.get("text") : content.get("caption");
        return string(map(formatted).get("text"));
    }

    private Map<String, Object> getChat(long id) throws IOException {
        return call("getChat", "chat_id", id);
    }

    private Map<String, Object> call(String name, Object... fields) throws IOException {
        Map<String, Object> response = td.call(typed(name, fields));
        if (response == null || type(response).isEmpty()) throw error("INVALID_TDLIB_RESPONSE");
        if ("error".equals(type(response)))
            throw error("TDLIB_" + number(response.get("code"), 0));
        return response;
    }

    private long chatId(Map<String, Object> input) throws IOException {
        String key = required(input, "key");
        if (!key.startsWith(prefix)) throw error("CHAT_NOT_FOUND");
        long value = parseId(key.substring(prefix.length()));
        if (!key(value).equals(key)) throw error("CHAT_NOT_FOUND");
        return value;
    }

    private String key(long id) { return prefix + id; }

    private static int limit(Map<?, ?> input) throws IOException {
        long take = number(input.get("take"), 50);
        if (take < 1 || take > 100) throw error("UNSUPPORTED_OPTION");
        return (int) take;
    }

    private static long parseId(Object value) throws IOException {
        try {
            long id = Long.parseLong(String.valueOf(value));
            if (id != 0 && id >= -9007199254740991L && id <= 9007199254740991L) return id;
        } catch (NumberFormatException ignored) {
            // Report the same SDK error for malformed and out-of-range values.
        }
        throw error("INVALID_INPUT");
    }

    private static String required(Map<?, ?> source, String field) throws IOException {
        String value = string(source.get(field));
        if (value.isEmpty()) throw error("INVALID_INPUT");
        return value;
    }

    private static String type(Map<?, ?> value) { return string(value.get("@type")); }

    private static String string(Object value) { return value instanceof String ? (String) value : ""; }

    private static long number(Object value, long fallback) {
        return value instanceof Number ? ((Number) value).longValue() : fallback;
    }

    private static Map<?, ?> map(Object value) {
        return value instanceof Map ? (Map<?, ?>) value : Collections.emptyMap();
    }

    private static List<?> list(Object value) {
        return value instanceof List ? (List<?>) value : Collections.emptyList();
    }

    private static List<Object> singleton(Object value) { return Collections.singletonList(value); }

    private static Map<String, Object> typed(String type, Object... fields) {
        Map<String, Object> result = obj(fields);
        result.put("@type", type);
        return result;
    }

    private static Map<String, Object> obj(Object... fields) {
        Map<String, Object> result = new LinkedHashMap<>();
        for (int i = 0; i < fields.length; i += 2) result.put((String) fields[i], fields[i + 1]);
        return result;
    }

    private static PingVelaException error(String code) { return new PingVelaException(code, 0); }
}
