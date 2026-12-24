package io.pingvela.local;

import io.pingvela.sdk.PingVelaException;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

final class ChangeFeed {
    private final String nonce = UUID.randomUUID().toString();
    private long revision;
    private int waiters;
    private boolean closed;

    static boolean affectsSdk(String type) {
        switch (type) {
            case "updateAuthorizationState":
            case "updateConnectionState":
            case "updateNewChat":
            case "updateChatAddedToList":
            case "updateChatRemovedFromList":
            case "updateChatPosition":
            case "updateChatDraftMessage":
            case "updateChatLastMessage":
            case "updateChatReadInbox":
            case "updateChatReadOutbox":
            case "updateChatTitle":
            case "updateChatPhoto":
            case "updateChatIsMarkedAsUnread":
            case "updateNewMessage":
            case "updateMessageSendSucceeded":
            case "updateMessageSendFailed":
            case "updateMessageContent":
            case "updateMessageEdited":
            case "updateMessageInteractionInfo":
            case "updateDeleteMessages":
            case "updateUser":
                return true;
            default:
                return false;
        }
    }

    synchronized void publish() {
        if (closed) return;
        revision++;
        notifyAll();
    }

    synchronized Map<String, Object> changes(String since, int waitMs) throws PingVelaException {
        if (waitMs < 0 || waitMs > 20_000) throw error("INVALID_INPUT");
        if (closed) throw error("WATCH_CLOSED");
        if (cursor().equals(since) && waitMs != 0) {
            if (waiters >= 128) throw error("TOO_MANY_WAITERS");
            waiters++;
            long initial = revision;
            long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(waitMs);
            try {
                while (!closed && revision == initial) {
                    long remaining = deadline - System.nanoTime();
                    if (remaining <= 0) break;
                    TimeUnit.NANOSECONDS.timedWait(this, remaining);
                }
            } catch (InterruptedException error) {
                Thread.currentThread().interrupt();
                throw error("INTERRUPTED");
            } finally {
                waiters--;
            }
        }
        if (closed) throw error("WATCH_CLOSED");
        String current = cursor();
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("cursor", current);
        result.put("changed", !current.equals(since));
        return result;
    }

    synchronized void close() {
        closed = true;
        notifyAll();
    }

    private String cursor() { return nonce + ":" + revision; }

    private static PingVelaException error(String code) { return new PingVelaException(code, 0); }
}
