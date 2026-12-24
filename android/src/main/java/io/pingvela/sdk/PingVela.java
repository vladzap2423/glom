package io.pingvela.sdk;

import io.pingvela.sdk.Models.Account;
import io.pingvela.sdk.Models.AuthState;
import io.pingvela.sdk.Models.Chat;
import io.pingvela.sdk.Models.Cursor;
import io.pingvela.sdk.Models.Match;
import io.pingvela.sdk.Models.Message;
import io.pingvela.sdk.Models.Status;
import java.io.IOException;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;

/** Synchronous SDK. On Android call it from a worker thread. */
public final class PingVela {
    public enum AuthOp { BEGIN, ANSWER, POLL, FORGET }

    private final Transport transport;
    private final String prefix;

    public PingVela(Transport transport) {
        this(transport, "");
    }

    private PingVela(Transport transport, String prefix) {
        this.transport = Objects.requireNonNull(transport);
        this.prefix = prefix;
    }

    public PingVela account(UUID id) {
        return new PingVela(transport, accountPath(id));
    }

    public List<Models.Device> devices() throws IOException {
        return call(globalPath("devices"), input(), d -> Models.list(d, Models.Device::new));
    }
    public Models.IssuedDevice issueDevice(String name, String account, boolean writable, long expires) throws IOException {
        return call(globalPath("issueDevice"), input("name", name, "account", account, "writable", writable,
                "expires", expires), Models.IssuedDevice::new);
    }
    public void revokeDevice(String id) throws IOException {
        call(globalPath("revokeDevice"), input("id", id), PingVela::checkOk);
    }

    public List<Account> listAccounts() throws IOException {
        return call("accounts/list", input(), data -> Models.list(data, Account::new));
    }

    public Account createAccount(String source) throws IOException {
        return call("accounts/create", input("source", source), Account::new);
    }

    public AuthState auth(UUID id, AuthOp op, Map<String, String> fields) throws IOException {
        return call(accountPath(id) + "auth", input("op", op.name().toLowerCase(Locale.ROOT),
                "fields", new LinkedHashMap<>(fields)), AuthState::new);
    }

    public void removeAccount(UUID id) throws IOException {
        call(accountPath(id) + "remove", input(), PingVela::checkOk);
    }

    public List<Chat> chats() throws IOException {
        return chats(null, null, null, null, null);
    }

    public List<Chat> chats(String source, Boolean unread, String query, Integer take, Integer offset)
            throws IOException {
        return call(prefix + "chats", input("source", source, "unread", unread, "query", query,
                "take", take, "offset", offset), data -> Models.list(data, Chat::new));
    }

    public List<Message> messages(String key) throws IOException {
        return messages(key, null, null, null);
    }

    public List<Message> messages(String key, Cursor before, String query, Integer take) throws IOException {
        return messages(key, before, query, take, null);
    }

    public List<Message> messages(String key, Cursor before, String query, Integer take, String fileKind) throws IOException {
        Map<String, Object> cursor = before == null ? null : input("t", before.t, "row", before.row);
        return call(prefix + "messages", input("key", key, "before", cursor, "query", query, "take", take, "fileKind", fileKind),
                data -> Models.list(data, Message::new));
    }

    public List<Match> search(String query) throws IOException {
        return search(query, null);
    }

    public List<Match> search(String query, Integer take) throws IOException {
        return call(prefix + "search", input("query", query, "take", take), data -> Models.list(data, Match::new));
    }

    public List<Status> status() throws IOException {
        return call(prefix + "status", input(), data -> Models.list(data, Status::new));
    }

    public String send(String key, String text) throws IOException {
        return send(key, text, null);
    }

    public String send(String key, String text, String reply) throws IOException {
        return call(prefix + "send", input("key", key, "text", text, "reply", reply), PingVela::note);
    }

    /** Returns optional provider submission metadata when available. */
    public Models.SendReceipt sendWithReceipt(String key, String text, String reply) throws IOException {
        return call(prefix + "send", input("key", key, "text", text, "reply", reply), Models.SendReceipt::new);
    }

    public void markRead(String key, String lastId, Boolean remote) throws IOException {
        Map<String, Object> data = input("key", key, "remote", remote);
        data.put("lastId", lastId);
        call(prefix + "markRead", data, PingVela::checkOk);
    }

    public String react(String key, String id, String emoji) throws IOException {
        return call(prefix + "react", input("key", key, "id", id, "emoji", emoji), PingVela::note);
    }

    public String avatar(String key) throws IOException {
        return call(prefix + "avatar", input("key", key), PingVela::base64);
    }

    public String download(String key, String id, Integer index) throws IOException {
        return call(prefix + "download", input("key", key, "id", id, "index", index), PingVela::base64);
    }

    public String upload(String key, String name, String base64, String caption, String reply) throws IOException {
        return upload(key, name, base64, caption, reply, null, null);
    }

    public Models.QueuedMessage enqueue(String requestId, String key, String text, String reply) throws IOException {
        return call(prefix + "enqueue", input("requestId", requestId, "key", key, "text", text, "reply", reply), Models.QueuedMessage::new);
    }
    public List<Models.QueuedMessage> outbox() throws IOException {
        return call(prefix + "outbox", input(), d -> Models.list(d, Models.QueuedMessage::new));
    }
    public Models.QueuedMessage cancelQueued(String requestId) throws IOException {
        return call(prefix + "cancelQueued", input("requestId", requestId), Models.QueuedMessage::new);
    }
    public Models.QueuedMessage resolveQueued(String requestId, boolean delivered) throws IOException {
        return call(prefix + "resolveQueued", input("requestId", requestId, "delivered", delivered), Models.QueuedMessage::new);
    }
    public List<Models.Proposal> proposals() throws IOException {
        return call(globalPath("proposals"), input(), d -> Models.list(d, Models.Proposal::new));
    }
    public String decide(String id, boolean approve) throws IOException {
        return call(globalPath("decide"), input("id", id, "approve", approve), PingVela::note);
    }
    public List<Models.Person> people() throws IOException {
        return call(globalPath("people"), input(), d -> Models.list(d, Models.Person::new));
    }
    public Models.Person savePerson(String id, String name, List<Models.Channel> channels) throws IOException {
        java.util.ArrayList<Map<String, Object>> data = new java.util.ArrayList<>();
        for (Models.Channel c : channels) data.add(input("account", c.account, "key", c.key));
        return call(globalPath("savePerson"), input("id", id, "name", name, "channels", data), Models.Person::new);
    }
    public void removePerson(String id) throws IOException {
        call(globalPath("removePerson"), input("id", id), PingVela::checkOk);
    }
    public List<Models.TimelineEntry> timeline(String id, Integer take, Cursor before, Integer channel) throws IOException {
        Map<String, Object> cursor = before == null ? null : input("t", before.t, "row", before.row, "channel", channel);
        return call(globalPath("timeline"), input("id", id, "take", take, "before", cursor), d -> Models.list(d, Models.TimelineEntry::new));
    }
    public List<String> capabilities(String key) throws IOException {
        return call(prefix + "capabilities", input("key", key), d -> Models.list(d, v -> Models.required(v, String.class)));
    }
    public String command(String key, Command request) throws IOException {
        return command(key, request.fields());
    }
    public String command(String key, Map<String, Object> request) throws IOException {
        return call(prefix + "command", input("key", key, "request", request), PingVela::note);
    }
    public String draft(String key) throws IOException {
        return call(prefix + "draft", input("key", key), d -> Models.required(Models.object(d).get("text"), String.class));
    }
    public String saveDraft(String key, String text) throws IOException {
        return call(prefix + "saveDraft", input("key", key, "text", text), d -> Models.required(Models.object(d).get("text"), String.class));
    }

    public static final int MAX_MEDIA_BYTES = 24 * 1024 * 1024;

    public static final class Change {
        public final String cursor;
        public final boolean changed;

        private Change(Object value) {
            Map<?, ?> data = Models.object(value);
            cursor = Models.required(data.get("cursor"), String.class);
            changed = Models.required(data.get("changed"), Boolean.class);
        }
    }

    public Change changes(String since, Integer waitMs) throws IOException {
        if (waitMs != null && (waitMs < 0 || waitMs > 20_000))
            throw new PingVelaException("INVALID_INPUT", 0);
        return call(prefix + "changes", input("since", since, "waitMs", waitMs), Change::new);
    }

    public byte[] avatarBytes(String key) throws IOException {
        return decodeMedia(avatar(key));
    }

    public byte[] downloadBytes(String key, String id, Integer index) throws IOException {
        return decodeMedia(download(key, id, index));
    }

    public String upload(String key, String name, String base64, String caption, String reply,
            String kind, Integer duration) throws IOException {
        if (base64 == null || base64.length() > MAX_MEDIA_BYTES * 4 / 3)
            throw new PingVelaException("INVALID_MEDIA", 0);
        if (duration != null && (duration < 0 || duration > 86_400))
            throw new PingVelaException("INVALID_INPUT", 0);
        return call(prefix + "upload", input("key", key, "name", name, "base64", base64,
                "caption", caption, "reply", reply, "kind", kind, "duration", duration), PingVela::note);
    }

    public String uploadBytes(String key, String name, byte[] bytes, String caption, String reply,
            String kind, Integer duration) throws IOException {
        if (bytes == null || bytes.length == 0 || bytes.length > MAX_MEDIA_BYTES)
            throw new PingVelaException("INVALID_MEDIA", 0);
        return upload(key, name, java.util.Base64.getEncoder().encodeToString(bytes), caption, reply, kind, duration);
    }

    public static byte[] decodeMedia(String base64) throws PingVelaException {
        if (base64 == null || base64.length() > MAX_MEDIA_BYTES * 4 / 3)
            throw new PingVelaException("INVALID_MEDIA", 0);
        try {
            return java.util.Base64.getDecoder().decode(base64);
        } catch (IllegalArgumentException error) {
            throw new PingVelaException("INVALID_MEDIA", 0);
        }
    }

    private static String base64(Object data) {
        return Models.required(Models.object(data).get("base64"), String.class);
    }

    private <T> T call(String path, Map<String, Object> input, Models.Decoder<T> decoder) throws IOException {
        Object data = transport.request(path, input);
        try {
            return decoder.decode(data);
        } catch (IllegalArgumentException error) {
            throw new PingVelaException("INVALID_RESPONSE", 0);
        }
    }

    private String globalPath(String operation) {
        return (prefix.isEmpty() ? "accounts/" : prefix) + operation;
    }

    private static String accountPath(UUID id) {
        return "accounts/" + Objects.requireNonNull(id) + "/";
    }

    private static Map<String, Object> input(Object... pairs) {
        Map<String, Object> input = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) {
            if (pairs[i + 1] != null) input.put((String) pairs[i], pairs[i + 1]);
        }
        return input;
    }

    private static String note(Object data) {
        return Models.required(Models.object(data).get("note"), String.class);
    }

    private static Void checkOk(Object data) {
        if (!Boolean.TRUE.equals(Models.object(data).get("ok"))) throw new IllegalArgumentException("Missing ok");
        return null;
    }
}
