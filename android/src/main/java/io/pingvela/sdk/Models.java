package io.pingvela.sdk;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;

public final class Models {
    private Models() {}

    public static final class Chat {
        public final String key;
        public final String source;
        public final String account;
        public final String id;
        public final String title;
        public final String nickname;
        public final Integer unread;
        public final boolean hasGap;
        public final String lastId;
        public final Long lastTime;
        public final String preview;

        Chat(Object value) {
            Map<?, ?> data = object(value);
            key = required(data.get("key"), String.class);
            source = required(data.get("source"), String.class);
            account = required(data.get("account"), String.class);
            id = required(data.get("id"), String.class);
            title = required(data.get("title"), String.class);
            nickname = data.get("nickname") == null ? null : required(data.get("nickname"), String.class);
            unread = data.get("unread") == null ? null : number(data.get("unread")).intValue();
            hasGap = required(data.get("hasGap"), Boolean.class);
            lastId = data.get("lastId") == null ? null : required(data.get("lastId"), String.class);
            lastTime = data.get("lastTime") == null ? null : number(data.get("lastTime")).longValue();
            preview = data.get("preview") == null ? null : required(data.get("preview"), String.class);
        }
    }

    public static final class Cursor {
        public final long t;
        public final long row;

        public Cursor(long t, long row) {
            this.t = t;
            this.row = row;
        }

        Cursor(Object value) {
            Map<?, ?> data = object(value);
            t = number(data.get("t")).longValue();
            row = number(data.get("row")).longValue();
        }
    }

    public static final class Attachment {
        public final int index;
        public final String kind;
        public final String name;
        public final Long size;
        public final int duration;
        public final String mimeType;

        Attachment(Object value) {
            Map<?, ?> data = object(value);
            index = number(data.get("index")).intValue();
            kind = required(data.get("kind"), String.class);
            name = required(data.get("name"), String.class);
            size = data.get("size") == null ? null : number(data.get("size")).longValue();
            duration = number(data.get("duration")).intValue();
            mimeType = data.get("mimeType") == null ? null : required(data.get("mimeType"), String.class);
        }
    }

    public static final class Message {
        public final String key;
        public final String id;
        public final long time;
        public final String author;
        public final String body;
        public final Cursor cursor;
        public final List<Attachment> files;
        public final String reply;
        public final List<Reaction> reactions;
        public final Quote quote;

        Message(Object value) {
            Map<?, ?> data = object(value);
            key = required(data.get("key"), String.class);
            id = required(data.get("id"), String.class);
            time = number(data.get("time")).longValue();
            author = required(data.get("author"), String.class);
            body = required(data.get("body"), String.class);
            cursor = new Cursor(data.get("cursor"));
            files = list(data.get("files"), Attachment::new);
            reply = data.get("reply") == null ? null : required(data.get("reply"), String.class);
            reactions = list(data.get("reactions"), Reaction::new);
            quote = data.get("quote") == null ? null : new Quote(data.get("quote"));
        }
    }

    public static final class Reaction {
        public final String emoji;
        public final int count;

        Reaction(Object value) {
            Map<?, ?> data = object(value);
            emoji = required(data.get("emoji"), String.class);
            count = number(data.get("count")).intValue();
        }
    }

    public static final class Quote {
        public final String author;
        public final String body;

        Quote(Object value) {
            Map<?, ?> data = object(value);
            author = required(data.get("author"), String.class);
            body = required(data.get("body"), String.class);
        }
    }

    public static final class Match {
        public final String key;
        public final String id;
        public final long time;
        public final String author;
        public final String body;
        public final String source;
        public final String account;
        public final String title;

        Match(Object value) {
            Map<?, ?> data = object(value);
            key = required(data.get("key"), String.class);
            id = required(data.get("id"), String.class);
            time = number(data.get("time")).longValue();
            author = required(data.get("author"), String.class);
            body = required(data.get("body"), String.class);
            source = required(data.get("source"), String.class);
            account = required(data.get("account"), String.class);
            title = required(data.get("title"), String.class);
        }
    }

    public static final class Status {
        public final String source;
        public final String label;
        public final Long time;

        Status(Object value) {
            Map<?, ?> data = object(value);
            source = required(data.get("source"), String.class);
            label = required(data.get("label"), String.class);
            time = data.get("time") == null ? null : number(data.get("time")).longValue();
        }
    }

    public static final class Account {
        public final String id;
        public final String source;

        Account(Object value) {
            Map<?, ?> data = object(value);
            id = required(data.get("id"), String.class);
            source = required(data.get("source"), String.class);
        }
    }

    public static final class AuthState {
        public final Boolean canQr;
        public final String note;
        public final String error;
        public final Boolean wait;
        public final String qr;
        public final String pairingCode;
        public final String step;
        public final String verificationUrl;
        public final List<AuthField> fields;

        AuthState(Object value) {
            Map<?, ?> data = object(value);
            canQr = data.get("canQr") == null ? null : required(data.get("canQr"), Boolean.class);
            note = data.get("note") == null ? null : required(data.get("note"), String.class);
            error = data.get("error") == null ? null : required(data.get("error"), String.class);
            wait = data.get("wait") == null ? null : required(data.get("wait"), Boolean.class);
            pairingCode = data.get("pairingCode") == null ? null : required(data.get("pairingCode"), String.class);
            qr = data.get("qr") == null ? null : required(data.get("qr"), String.class);
            step = data.get("step") == null ? null : required(data.get("step"), String.class);
            verificationUrl = data.get("verificationUrl") == null ? null : required(data.get("verificationUrl"), String.class);
            fields = data.get("fields") == null ? null : list(data.get("fields"), AuthField::new);
        }
    }

    public static final class AuthField {
        public final String id;
        public final String label;
        public final Boolean optional;

        AuthField(Object value) {
            Map<?, ?> data = object(value);
            id = required(data.get("id"), String.class);
            label = required(data.get("label"), String.class);
            optional = data.get("optional") == null ? null : required(data.get("optional"), Boolean.class);
        }
    }

    public static class Device {
        public final String id, name, account;
        public final boolean writable;
        public final long expires;
        Device(Object value) {
            Map<?, ?> d = object(value);
            id = required(d.get("id"), String.class);
            name = required(d.get("name"), String.class);
            account = required(d.get("account"), String.class);
            writable = required(d.get("writable"), Boolean.class);
            expires = number(d.get("expires")).longValue();
        }
    }
    public static final class IssuedDevice extends Device {
        public final String token;
        IssuedDevice(Object value) {
            super(value);
            token = required(object(value).get("token"), String.class);
        }
    }
    public static final class SendReceipt {
        public final String note, id, receipt;
        SendReceipt(Object value) {
            Map<?, ?> d = object(value);
            note = required(d.get("note"), String.class);
            id = d.get("id") == null ? null : required(d.get("id"), String.class);
            receipt = d.get("receipt") == null ? null : required(d.get("receipt"), String.class);
        }
    }

    public static final class QueuedMessage {
        public final String requestId, key, text, reply, state, messageId;
        public final long createdAt, updatedAt;
        QueuedMessage(Object value) {
            Map<?, ?> d = object(value);
            requestId = required(d.get("requestId"), String.class);
            key = required(d.get("key"), String.class);
            text = required(d.get("text"), String.class);
            reply = d.get("reply") == null ? null : required(d.get("reply"), String.class);
            state = required(d.get("state"), String.class);
            messageId = d.get("messageId") == null ? null : required(d.get("messageId"), String.class);
            createdAt = number(d.get("createdAt")).longValue();
            updatedAt = number(d.get("updatedAt")).longValue();
        }
    }

    public static final class Channel {
        public final String account, key;
        public Channel(String account, String key) { this.account = account; this.key = key; }
        Channel(Object value) {
            Map<?, ?> d = object(value);
            account = required(d.get("account"), String.class);
            key = required(d.get("key"), String.class);
        }
    }
    public static final class Person {
        public final String id, name;
        public final List<Channel> channels;
        Person(Object value) {
            Map<?, ?> d = object(value);
            id = required(d.get("id"), String.class);
            name = required(d.get("name"), String.class);
            channels = list(d.get("channels"), Channel::new);
        }
    }
    public static final class Proposal {
        public final String id, alias, account, key, text, reply;
        public final long expires;
        Proposal(Object value) {
            Map<?, ?> d = object(value);
            id = required(d.get("id"), String.class);
            alias = required(d.get("alias"), String.class);
            account = required(d.get("account"), String.class);
            key = required(d.get("key"), String.class);
            text = required(d.get("text"), String.class);
            reply = d.get("reply") == null ? null : required(d.get("reply"), String.class);
            expires = number(d.get("expires")).longValue();
        }
    }
    public static final class TimelineEntry {
        public final Message message;
        public final String account;
        public final int channel;
        TimelineEntry(Object value) {
            Map<?, ?> d = object(value);
            message = new Message(value);
            account = required(d.get("account"), String.class);
            channel = number(d.get("channel")).intValue();
        }
    }

    interface Decoder<T> {
        T decode(Object data);
    }

    static <T> List<T> list(Object data, Decoder<T> decoder) {
        List<?> source = required(data, List.class);
        List<T> items = new ArrayList<>(source.size());
        for (Object value : source) items.add(decoder.decode(value));
        return Collections.unmodifiableList(items);
    }

    static Map<?, ?> object(Object value) {
        return required(value, Map.class);
    }

    static <T> T required(Object value, Class<T> expected) {
        if (!expected.isInstance(value)) throw new IllegalArgumentException("Invalid response field");
        return expected.cast(value);
    }

    private static Number number(Object value) {
        return required(value, Number.class);
    }
}
