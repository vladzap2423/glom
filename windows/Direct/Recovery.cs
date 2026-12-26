using System.Security.Cryptography;
using System.Text.Json;

namespace PingVela.Direct;

public sealed record TransferInfo(string TransferId, string State, string Direction, string Key,
    string? Name, string? Id, int? Index, long Size, long Bytes, int ChunkSize, long ExpiresAt,
    string? Error, NoteResult? Result, string? PrefixSha256);

public sealed partial class DirectClient
{
    /// <summary>Open a restored Telegram archive offline using its profile key.</summary>
    public static Task<DirectClient> OpenRestoredTelegramAsync(string executable, string directory,
        Guid slot, byte[] key) =>
        OpenCoreAsync(executable, directory, key,
            new { op = "open", source = "Telegram", dir = directory, slot = slot.ToString("D") });

    public Task<TransferInfo[]> ListTransfersAsync(CancellationToken cancellationToken = default) =>
        CallAsync<TransferInfo[]>("transferList", new { }, cancellationToken);

    /// <summary>Explicitly discard a transfer. Cancelling an active send cannot guarantee recall.</summary>
    public async Task CancelAndCloseTransferAsync(string transferId, CancellationToken cancellationToken = default)
    {
        await CallAsync<Transfer>("transferCancel", new { transferId }, cancellationToken).ConfigureAwait(false);
        await CloseTransferAsync(transferId, cancellationToken).ConfigureAwait(false);
    }

    public async Task CloseTransferAsync(string transferId, CancellationToken cancellationToken = default)
    {
        await CallAsync<JsonElement>("transferClose", new { transferId }, cancellationToken).ConfigureAwait(false);
    }

    /// <summary>Supply the whole original file. Only a verified staging job can initiate a send.</summary>
    public async Task<NoteResult> ResumeUploadAsync(string transferId, Stream source,
        IProgress<TransferProgress>? progress = null, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(source);
        if (!source.CanSeek || !source.CanRead) throw new PingVelaException("INVALID_INPUT");
        var job = await CallAsync<TransferInfo>("transferResume", new { transferId }, cancellationToken).ConfigureAwait(false);
        if (job.TransferId != transferId || job.Direction != "upload") throw new PingVelaException("TRANSFER_STATE");
        var status = new Transfer(transferId, job.State, job.Bytes, job.Size, job.ChunkSize, job.Error, job.Result);
        if (job.State == "staging")
        {
            if (source.Length != job.Size) throw new PingVelaException("TRANSFER_SIZE");
            await VerifyPrefixAsync(source, job, job.Bytes, cancellationToken).ConfigureAwait(false);
            var buffer = new byte[job.ChunkSize];
            try
            {
                long offset = job.Bytes;
                while (offset < job.Size)
                {
                    int count = (int)Math.Min(job.Size - offset, buffer.Length);
                    await source.ReadExactlyAsync(buffer.AsMemory(0, count), cancellationToken).ConfigureAwait(false);
                    var ack = await CallAsync<Transfer>("uploadChunk",
                        new { transferId, offset, base64 = Convert.ToBase64String(buffer, 0, count) },
                        cancellationToken).ConfigureAwait(false);
                    offset += count;
                    if (ack.State != "staging" || ack.Bytes != offset)
                        throw new PingVelaException("TRANSFER_OFFSET");
                    progress?.Report(new("staging", offset, job.Size));
                }
            }
            finally { Array.Clear(buffer); }
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                status = await CallAsync<Transfer>("uploadFinish", new { transferId }, cancellationToken).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is PingVelaException or JsonException)
            {
                throw new PingVelaException("SEND_UNCONFIRMED");
            }
        }
        while (status.State == "sending")
        {
            progress?.Report(new("sending", status.Bytes, job.Size));
            status = await PollAsync(transferId, cancellationToken).ConfigureAwait(false);
        }
        if (status.State != "sent" || status.Result == null)
            throw new PingVelaException(status.Error ?? "SEND_UNCONFIRMED");
        await ReleaseTransferAsync(transferId).ConfigureAwait(false);
        return status.Result;
    }

    /// <summary>The destination must contain just the existing prefix, starting at byte zero.</summary>
    public async Task<long> ResumeDownloadAsync(string transferId, Stream destination,
        IProgress<TransferProgress>? progress = null, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(destination);
        if (!destination.CanSeek || !destination.CanRead || !destination.CanWrite)
            throw new PingVelaException("INVALID_INPUT");
        long offset = destination.Length;
        var request = new { transferId, offset };
        var job = await CallAsync<TransferInfo>("transferResume", request, cancellationToken).ConfigureAwait(false);
        if (job.TransferId != transferId || job.Direction != "download") throw new PingVelaException("TRANSFER_STATE");
        if (job.State == "downloading")
        {
            var status = await PollAsync(transferId, cancellationToken).ConfigureAwait(false);
            while (status.State == "downloading")
            {
                progress?.Report(new("downloading", status.Bytes, null));
                status = await PollAsync(transferId, cancellationToken).ConfigureAwait(false);
            }
            if (status.State != "ready") throw new PingVelaException(status.Error ?? "DOWNLOAD_CANCELLED");
            job = await CallAsync<TransferInfo>("transferResume", request, cancellationToken).ConfigureAwait(false);
        }
        if (job.State != "ready" || job.TransferId != transferId || job.Direction != "download")
            throw new PingVelaException(job.Error ?? "TRANSFER_STATE");
        await VerifyPrefixAsync(destination, job, offset, cancellationToken).ConfigureAwait(false);
        while (offset < job.Size)
        {
            var chunk = await CallAsync<Chunk>("downloadChunk", new { transferId, offset }, cancellationToken).ConfigureAwait(false);
            var data = chunk.Base64 ?? throw new PingVelaException("INVALID_RESPONSE");
            try
            {
                if (chunk.Offset != offset || data.Length != Math.Min(job.ChunkSize, job.Size - offset) ||
                    chunk.Eof != (offset + data.Length == job.Size))
                    throw new PingVelaException("TRANSFER_OFFSET");
                await destination.WriteAsync(data, cancellationToken).ConfigureAwait(false);
                offset += data.Length;
                progress?.Report(new("copying", offset, job.Size));
            }
            finally { Array.Clear(data); }
        }
        await destination.FlushAsync(cancellationToken).ConfigureAwait(false);
        await ReleaseTransferAsync(transferId).ConfigureAwait(false);
        return offset;
    }

    private static async Task VerifyPrefixAsync(Stream stream, TransferInfo job, long length, CancellationToken token)
    {
        if (job.Size is <= 0 or > MaxMedia || job.ChunkSize is <= 0 or > MaxChunk ||
            length < 0 || length > job.Size || job.PrefixSha256?.Length != 64)
            throw new PingVelaException("TRANSFER_OFFSET");
        var original = stream.Position;
        var buffer = new byte[MaxChunk];
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        try
        {
            stream.Position = 0;
            while (length > 0)
            {
                int count = (int)Math.Min(length, buffer.Length);
                await stream.ReadExactlyAsync(buffer.AsMemory(0, count), token).ConfigureAwait(false);
                hash.AppendData(buffer, 0, count);
                length -= count;
            }
            if (!string.Equals(Convert.ToHexString(hash.GetHashAndReset()), job.PrefixSha256, StringComparison.OrdinalIgnoreCase))
                throw new PingVelaException("TRANSFER_PREFIX_MISMATCH");
        }
        catch
        {
            stream.Position = original;
            throw;
        }
        finally { Array.Clear(buffer); }
    }
}
