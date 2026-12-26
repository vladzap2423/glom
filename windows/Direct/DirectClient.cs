using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace PingVela.Direct;

/// <summary>A single account backed by the local Go provider. Dispose to release the slot.</summary>
public sealed partial class DirectClient : IAsyncDisposable
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web)
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull
    };
    private readonly Process process;
    private readonly Stream input;
    private readonly StreamReader output;
    private readonly SemaphoreSlim gate = new(1, 1);
    private bool closed;

    private DirectClient(Process process)
    {
        this.process = process;
        input = process.StandardInput.BaseStream;
        output = process.StandardOutput;
        _ = process.StandardError.BaseStream.CopyToAsync(Stream.Null);
    }

    /// <summary>The caller owns the 32-byte key and should clear it after opening.</summary>
    public static async Task<DirectClient> OpenAsync(string executable, Source source,
        string directory, Guid slot, byte[] key)
    {
        if (source is not (Source.MAX or Source.WhatsApp))
            throw new PingVelaException("INVALID_CONFIG");
        return await OpenCoreAsync(executable, directory, key,
            new { op = "open", source = source.ToString(), dir = directory, slot = slot.ToString("D") }).ConfigureAwait(false);
    }

    /// <summary>Load TDLib from a trusted installation controlled by the host.</summary>
    public static async Task<DirectClient> OpenTelegramAsync(string executable, string directory,
        Guid slot, byte[] key, string tdlibPath, int apiId, string apiHash)
    {
        if (!Path.IsPathFullyQualified(tdlibPath) || !File.Exists(tdlibPath) ||
            apiId <= 0 || string.IsNullOrWhiteSpace(apiHash))
            throw new PingVelaException("INVALID_CONFIG");
        return await OpenCoreAsync(executable, directory, key,
            new { op = "open", source = "Telegram", dir = directory, slot = slot.ToString("D"),
                tdlibPath, apiId, apiHash }).ConfigureAwait(false);
    }

    private static async Task<DirectClient> OpenCoreAsync(string executable, string directory,
        byte[] key, object request)
    {
        ArgumentNullException.ThrowIfNull(key);
        if (key.Length != 32 ||
            !Path.IsPathFullyQualified(directory) || !Path.IsPathFullyQualified(executable))
            throw new PingVelaException("INVALID_CONFIG");
        var start = new ProcessStartInfo(executable)
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true,
            // The Go helper writes UTF-8 JSON regardless of the Windows console code page.
            StandardOutputEncoding = Encoding.UTF8
        };
        var process = Process.Start(start) ?? throw new PingVelaException("PROCESS_ERROR");
        var client = new DirectClient(process);
        try
        {
            await client.input.WriteAsync(key).ConfigureAwait(false);
            await client.ExchangeAsync(request).ConfigureAwait(false);
            return client;
        }
        catch
        {
            client.Terminate();
            throw;
        }
    }

    // Cancellation applies while waiting for the pipe. Once dispatched, a request
    // must finish reading its response to keep the stream synchronized.
    public async Task<T> CallAsync<T>(string operation, object? input = null,
        CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(operation) || operation is "open" or "close")
            throw new PingVelaException("INVALID_OPERATION");
        await gate.WaitAsync(cancellationToken).ConfigureAwait(false);
        try
        {
            if (closed) throw new PingVelaException("CLOSED");
            var result = await ExchangeAsync(new { op = operation, input = input ?? new { } }).ConfigureAwait(false);
            return result.Deserialize<T>(Json) ?? throw new PingVelaException("INVALID_RESPONSE");
        }
        finally { gate.Release(); }
    }

    private async Task<JsonElement> ExchangeAsync(object request)
    {
        byte[] bytes = JsonSerializer.SerializeToUtf8Bytes(request, Json);
        try
        {
            if (bytes.Length >= 36 * 1024 * 1024) throw new PingVelaException("TOO_LARGE");
            await input.WriteAsync(bytes).ConfigureAwait(false);
            await input.WriteAsync(new byte[] { 10 }).ConfigureAwait(false);
            await input.FlushAsync().ConfigureAwait(false);
            string? line = await output.ReadLineAsync().ConfigureAwait(false);
            if (line is null) throw new IOException("Provider exited.");
            using var doc = JsonDocument.Parse(line);
            if (doc.RootElement.TryGetProperty("error", out var error))
                throw new PingVelaException(error.GetString() ?? "PROVIDER_ERROR");
            return doc.RootElement.GetProperty("result").Clone();
        }
        catch (PingVelaException) { throw; }
        catch (Exception ex) when (ex is IOException or JsonException or KeyNotFoundException or InvalidOperationException)
        {
            Terminate();
            throw new PingVelaException("PROCESS_ERROR");
        }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }

    private void Terminate()
    {
        closed = true;
        try { input.Dispose(); } catch (IOException) { }
        try { if (!process.HasExited) process.Kill(entireProcessTree: true); } catch (InvalidOperationException) { }
        process.Dispose();
    }

    public async ValueTask DisposeAsync()
    {
        await gate.WaitAsync().ConfigureAwait(false);
        try
        {
            if (closed) return;
            try { await ExchangeAsync(new { op = "close" }).ConfigureAwait(false); }
            finally { if (!closed) Terminate(); }
        }
        finally { gate.Release(); }
    }

    public Task<AuthState> AuthAsync(AuthOp op = AuthOp.Begin,
        IReadOnlyDictionary<string, string>? fields = null, CancellationToken cancellationToken = default) =>
        CallAsync<AuthState>("auth", new { op = op.ToString().ToLowerInvariant(), fields = fields ?? new Dictionary<string, string>() }, cancellationToken);
    public Task<Chat[]> ChatsAsync(ChatOptions? options = null, CancellationToken cancellationToken = default) =>
        CallAsync<Chat[]>("chats", options ?? new ChatOptions(), cancellationToken);
    public Task<Message[]> MessagesAsync(string key, MessageOptions? options = null, CancellationToken cancellationToken = default) =>
        CallAsync<Message[]>("messages", new { key, before = options?.Before, query = options?.Query, take = options?.Take, fileKind = options?.FileKind }, cancellationToken);
    public Task<Match[]> SearchAsync(string query, int? take = null, CancellationToken cancellationToken = default) =>
        CallAsync<Match[]>("search", new { query, take }, cancellationToken);
    public Task<Acknowledgement> MarkReadAsync(string key, string? lastId, bool remote = false, CancellationToken cancellationToken = default) =>
        CallAsync<Acknowledgement>("markRead", new { key, lastId, remote }, cancellationToken);
    public Task<NoteResult> ReactAsync(string key, string id, string emoji, CancellationToken cancellationToken = default) =>
        CallAsync<NoteResult>("react", new { key, id, emoji }, cancellationToken);
    public Task<MediaResult> AvatarAsync(string key, CancellationToken cancellationToken = default) =>
        CallAsync<MediaResult>("avatar", new { key }, cancellationToken);
    public Task<MediaResult> DownloadAsync(string key, string id, int index = 0, CancellationToken cancellationToken = default) =>
        CallAsync<MediaResult>("download", new { key, id, index }, cancellationToken);
    public Task<NoteResult> UploadAsync(UploadMessage message, CancellationToken cancellationToken = default) =>
        CallAsync<NoteResult>("upload", message, cancellationToken);
    public Task<string[]> CapabilitiesAsync(string key, CancellationToken cancellationToken = default) =>
        CallAsync<string[]>("capabilities", new { key }, cancellationToken);
    public Task<NoteResult> CommandAsync(string key, Command request, CancellationToken cancellationToken = default) =>
        CallAsync<NoteResult>("command", new { key, request }, cancellationToken);
    public Task<DraftResult> DraftAsync(string key, CancellationToken cancellationToken = default) =>
        CallAsync<DraftResult>("draft", new { key }, cancellationToken);
    public Task<DraftResult> SaveDraftAsync(string key, string text, CancellationToken cancellationToken = default) =>
        CallAsync<DraftResult>("saveDraft", new { key, text }, cancellationToken);
    public Task<NoteResult> SendAsync(SendMessage message, CancellationToken cancellationToken = default) =>
        CallAsync<NoteResult>("send", message, cancellationToken);
    public Task<QueuedMessage> EnqueueAsync(QueueMessage message, CancellationToken cancellationToken = default) =>
        CallAsync<QueuedMessage>("enqueue", message, cancellationToken);
    public Task<QueuedMessage[]> OutboxAsync(CancellationToken cancellationToken = default) =>
        CallAsync<QueuedMessage[]>("outbox", new { }, cancellationToken);
    public Task<QueuedMessage> CancelQueuedAsync(string requestId, CancellationToken cancellationToken = default) =>
        CallAsync<QueuedMessage>("cancelQueued", new { requestId }, cancellationToken);
    public Task<QueuedMessage> ResolveQueuedAsync(string requestId, bool delivered, CancellationToken cancellationToken = default) =>
        CallAsync<QueuedMessage>("resolveQueued", new { requestId, delivered }, cancellationToken);
    public Task<Status[]> StatusAsync(CancellationToken cancellationToken = default) =>
        CallAsync<Status[]>("status", cancellationToken: cancellationToken);
    public Task<Change> ChangesAsync(string? since = null, int waitMs = 0, CancellationToken cancellationToken = default) =>
        CallAsync<Change>("changes", new { since, waitMs }, cancellationToken);
}
