namespace PingVela.Direct;

public sealed record ChangeEvent(string Kind, string? Key);
public sealed record ChangeBatch(string Cursor, bool Changed, bool Reset, ChangeEvent[] Events)
{
    internal const int MaxEvents = 256;
    internal const int MaxChatKeys = 64;

    /// <summary>Null requests a full refresh. An empty list means no chats changed.</summary>
    public string[]? AffectedChatKeys
    {
        get
        {
            if (Reset) return null;
            if (!Changed) return [];
            if (Events is not { Length: > 0 and <= MaxEvents }) return null;
            var keys = new List<string>();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            foreach (var item in Events)
            {
                if (item?.Kind is not ("chat" or "messages" or "read" or "draft") ||
                    string.IsNullOrWhiteSpace(item.Key) || System.Text.Encoding.UTF8.GetByteCount(item.Key) > 2048)
                    return null;
                if (seen.Add(item.Key)) keys.Add(item.Key);
                if (keys.Count > MaxChatKeys) return null;
            }
            return keys.ToArray();
        }
    }
}

public sealed partial class DirectClient
{
    private sealed record BatchResponse(string Cursor, bool Changed, bool? Reset, ChangeEvent[]? Events);

    /// <summary>Refresh the full snapshot on reset. A legacy helper may omit change details.</summary>
    public async Task<ChangeBatch> ChangeBatchAsync(string? since = null, int waitMs = 0,
        CancellationToken cancellationToken = default)
    {
        if (waitMs is < 0 or > 20000) throw new PingVelaException("INVALID_INPUT");
        var batch = await CallAsync<BatchResponse>("changes", new { since, waitMs, details = true },
            cancellationToken).ConfigureAwait(false);
        if (string.IsNullOrWhiteSpace(batch.Cursor)) throw new PingVelaException("INVALID_RESPONSE");
        if (!batch.Changed) return new ChangeBatch(batch.Cursor, false, batch.Reset == true, []);
        if (batch.Reset != false || batch.Events is not { Length: > 0 and <= ChangeBatch.MaxEvents } ||
            !batch.Events.All(IsKnownChange))
            return new ChangeBatch(batch.Cursor, true, true, []);
        return new ChangeBatch(batch.Cursor, true, false, batch.Events);
    }

    private static bool IsKnownChange(ChangeEvent? item) => item?.Kind switch
    {
        "names" or "connection" => string.IsNullOrEmpty(item.Key),
        "chat" or "messages" or "read" or "draft" or "outbox" => !string.IsNullOrWhiteSpace(item.Key),
        _ => false
    };

    /// <summary>Return existing chats for 1 to 64 distinct, account-scoped keys.</summary>
    public async Task<Chat[]> ChatsByKeysAsync(IReadOnlyCollection<string> keys,
        CancellationToken cancellationToken = default)
    {
        if (keys is null || keys.Count is < 1 or > ChangeBatch.MaxChatKeys) throw new PingVelaException("INVALID_INPUT");
        var requested = new HashSet<string>(StringComparer.Ordinal);
        foreach (var key in keys)
            if (string.IsNullOrWhiteSpace(key) || System.Text.Encoding.UTF8.GetByteCount(key) > 2048 || !requested.Add(key))
                throw new PingVelaException("INVALID_INPUT");

        var chats = await CallAsync<Chat[]>("chats", new { keys = requested, take = requested.Count },
            cancellationToken).ConfigureAwait(false);
        foreach (var chat in chats)
            if (chat == null || !requested.Remove(chat.Key))
                throw new PingVelaException("INVALID_RESPONSE");
        return chats;
    }
}
