namespace PingVela;

public sealed class PingVelaClient : IDisposable
{
    private readonly HttpTransport transport;

    public PingVelaClient(string baseUrl, string token, int timeoutMs = 30_000, HttpMessageHandler? handler = null)
    {
        transport = new HttpTransport(baseUrl, token, timeoutMs, handler);
        Default = new PingVelaAccountClient(transport, "");
    }

    public PingVelaAccountClient Default { get; }

    public Task<Device[]> DevicesAsync(CancellationToken cancellationToken = default) =>
        transport.RequestAsync<Device[]>("accounts/devices", new { }, cancellationToken);
    public Task<IssuedDevice> IssueDeviceAsync(DeviceInput device, CancellationToken cancellationToken = default) =>
        transport.RequestAsync<IssuedDevice>("accounts/issueDevice", device, cancellationToken);
    public Task<Acknowledgement> RevokeDeviceAsync(string id, CancellationToken cancellationToken = default) =>
        transport.RequestAsync<Acknowledgement>("accounts/revokeDevice", new { id }, cancellationToken);

    public Task<Account[]> ListAsync(CancellationToken cancellationToken = default) =>
        transport.RequestAsync<Account[]>("accounts/list", new { }, cancellationToken);

    public Task<Account> CreateAsync(Source source, CancellationToken cancellationToken = default)
    {
        if (!Enum.IsDefined(source))
            throw new PingVelaException("INVALID_SOURCE");
        return transport.RequestAsync<Account>("accounts/create", new { source }, cancellationToken);
    }

    public PingVelaAccountClient Account(string id)
    {
        if (id?.Length != 36 || !Guid.TryParseExact(id, "D", out _))
            throw new PingVelaException("INVALID_ACCOUNT");
        return new PingVelaAccountClient(transport, $"accounts/{id.ToLowerInvariant()}/");
    }

    public void Dispose() => transport.Dispose();
}

public sealed class PingVelaAccountClient
{
    public const int MaxMediaBytes = 24 * 1024 * 1024;

    private readonly HttpTransport transport;
    private readonly string prefix;

    internal PingVelaAccountClient(HttpTransport transport, string prefix)
    {
        this.transport = transport;
        this.prefix = prefix;
    }

    public Task<AuthState> AuthAsync(
        AuthOp op = AuthOp.Begin, IReadOnlyDictionary<string, string>? fields = null,
        CancellationToken cancellationToken = default)
    {
        if (!Enum.IsDefined(op))
            throw new PingVelaException("INVALID_OPERATION");
        return Request<AuthState>("auth", new
        {
            op = op.ToString().ToLowerInvariant(),
            fields = fields ?? new Dictionary<string, string>()
        }, cancellationToken);
    }

    public Task<Acknowledgement> RemoveAsync(CancellationToken cancellationToken = default) =>
        Request<Acknowledgement>("remove", new { }, cancellationToken);

    public Task<Acknowledgement> MarkReadAsync(
        string key, string? lastId, bool remote = false, CancellationToken cancellationToken = default) =>
        Request<Acknowledgement>("markRead", new MarkReadRequest(key, lastId, remote), cancellationToken);

    public Task<NoteResult> ReactAsync(
        string key, string id, string emoji, CancellationToken cancellationToken = default) =>
        Request<NoteResult>("react", new { key, id, emoji }, cancellationToken);

    public Task<Chat[]> ChatsAsync(ChatOptions? options = null, CancellationToken cancellationToken = default) =>
        Request<Chat[]>("chats", options ?? new ChatOptions(), cancellationToken);

    public Task<Message[]> MessagesAsync(
        string key, MessageOptions? options = null, CancellationToken cancellationToken = default) =>
        Request<Message[]>("messages", new { key, before = options?.Before, query = options?.Query, take = options?.Take, fileKind = options?.FileKind }, cancellationToken);

    public Task<Match[]> SearchAsync(string query, int? take = null, CancellationToken cancellationToken = default) =>
        Request<Match[]>("search", new { query, take }, cancellationToken);

    public Task<Status[]> StatusAsync(CancellationToken cancellationToken = default) =>
        Request<Status[]>("status", new { }, cancellationToken);

    public Task<NoteResult> SendAsync(SendMessage message, CancellationToken cancellationToken = default) =>
        Request<NoteResult>("send", message, cancellationToken);

    public Task<Change> ChangesAsync(string? since = null, int waitMs = 0, CancellationToken cancellationToken = default) =>
        Request<Change>("changes", new { since, waitMs }, cancellationToken);

    public Task<MediaResult> AvatarAsync(string key, CancellationToken cancellationToken = default) =>
        Request<MediaResult>("avatar", new { key }, cancellationToken);

    public Task<MediaResult> DownloadAsync(
        string key, string id, int index = 0, CancellationToken cancellationToken = default) =>
        Request<MediaResult>("download", new { key, id, index }, cancellationToken);

    public Task<NoteResult> UploadAsync(UploadMessage message, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(message);
        if (message.Base64.Length > MaxMediaBytes / 3 * 4)
            throw new PingVelaException("TOO_LARGE", 413);
        return Request<NoteResult>("upload", message, cancellationToken);
    }

    public Task<QueuedMessage> EnqueueAsync(QueueMessage message, CancellationToken cancellationToken = default) =>
        Request<QueuedMessage>("enqueue", message, cancellationToken);
    public Task<QueuedMessage[]> OutboxAsync(CancellationToken cancellationToken = default) =>
        Request<QueuedMessage[]>("outbox", new { }, cancellationToken);
    public Task<QueuedMessage> CancelQueuedAsync(string requestId, CancellationToken cancellationToken = default) =>
        Request<QueuedMessage>("cancelQueued", new { requestId }, cancellationToken);
    public Task<QueuedMessage> ResolveQueuedAsync(string requestId, bool delivered, CancellationToken cancellationToken = default) =>
        Request<QueuedMessage>("resolveQueued", new { requestId, delivered }, cancellationToken);
    public Task<Proposal[]> ProposalsAsync(CancellationToken cancellationToken = default) =>
        Request<Proposal[]>("proposals", new { }, cancellationToken);
    public Task<NoteResult> DecideAsync(string id, bool approve, CancellationToken cancellationToken = default) =>
        Request<NoteResult>("decide", new { id, approve }, cancellationToken);
    public Task<Person[]> PeopleAsync(CancellationToken cancellationToken = default) =>
        Request<Person[]>("people", new { }, cancellationToken);
    public Task<Person> SavePersonAsync(PersonInput person, CancellationToken cancellationToken = default) =>
        Request<Person>("savePerson", person, cancellationToken);
    public Task<Acknowledgement> RemovePersonAsync(string id, CancellationToken cancellationToken = default) =>
        Request<Acknowledgement>("removePerson", new { id }, cancellationToken);
    public Task<TimelineEntry[]> TimelineAsync(string id, int? take = null, TimelineCursor? before = null,
        CancellationToken cancellationToken = default) =>
        Request<TimelineEntry[]>("timeline", new { id, take, before }, cancellationToken);
    public Task<string[]> CapabilitiesAsync(string key, CancellationToken cancellationToken = default) =>
        Request<string[]>("capabilities", new { key }, cancellationToken);
    public Task<NoteResult> CommandAsync(string key, Command request, CancellationToken cancellationToken = default) =>
        Request<NoteResult>("command", new { key, request }, cancellationToken);
    public Task<DraftResult> DraftAsync(string key, CancellationToken cancellationToken = default) =>
        Request<DraftResult>("draft", new { key }, cancellationToken);
    public Task<DraftResult> SaveDraftAsync(string key, string text, CancellationToken cancellationToken = default) =>
        Request<DraftResult>("saveDraft", new { key, text }, cancellationToken);

    private Task<T> Request<T>(string operation, object input, CancellationToken cancellationToken) =>
        transport.RequestAsync<T>((prefix.Length == 0 && operation is ("proposals" or "decide" or "people" or "savePerson" or "removePerson" or "timeline") ? "accounts/" : prefix) + operation, input, cancellationToken);

    private sealed record MarkReadRequest(string Key,
        [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.Never)]
        string? LastId, bool Remote);
}
