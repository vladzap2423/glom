namespace PingVela.Direct;

public sealed record TransferProgress(string State, long Bytes, long? Total);

public sealed partial class DirectClient
{
    private const int MaxChunk = 256 * 1024;
    private const long MaxMedia = 256L * 1024 * 1024;

    private sealed record Transfer(string TransferId, string State, long Bytes, long Size,
        int ChunkSize, string? Error, NoteResult? Result);
    private sealed record Chunk(long Offset, byte[] Base64, bool Eof);

    /// <summary>Read exactly size bytes from the current position. Never retry an unconfirmed send automatically.</summary>
    public async Task<NoteResult> UploadStreamAsync(string key, string name, Stream source, long size,
        string? caption = null, string? reply = null, string? kind = null, double? duration = null,
        IProgress<TransferProgress>? progress = null, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(source);
        if (!source.CanRead || size <= 0) throw new PingVelaException("INVALID_INPUT");
        if (size > MaxMedia) throw new PingVelaException("TOO_LARGE");
        var start = await CallAsync<Transfer>("uploadStart",
            new { key, name, size, caption, reply, kind, duration }, cancellationToken).ConfigureAwait(false);
        var transferId = start.TransferId;
        try
        {
            if (start.State != "staging" || start.ChunkSize is <= 0 or > MaxChunk)
                throw new PingVelaException("INVALID_RESPONSE");
            var buffer = new byte[start.ChunkSize];
            long offset = 0;
            try
            {
                while (offset < size)
                {
                    int count = (int)Math.Min(size - offset, buffer.Length);
                    await source.ReadExactlyAsync(buffer.AsMemory(0, count), cancellationToken).ConfigureAwait(false);
                    var ack = await CallAsync<Transfer>("uploadChunk",
                        new { transferId, offset, base64 = Convert.ToBase64String(buffer, 0, count) },
                        cancellationToken).ConfigureAwait(false);
                    offset += count;
                    if (ack.State != "staging" || ack.Bytes != offset)
                        throw new PingVelaException("TRANSFER_OFFSET");
                    progress?.Report(new("staging", offset, size));
                }
            }
            finally { Array.Clear(buffer); }

            cancellationToken.ThrowIfCancellationRequested();
            // From this point even a cancelled or disconnected caller may have sent the file.
            try
            {
                var status = await CallAsync<Transfer>("uploadFinish", new { transferId }, cancellationToken).ConfigureAwait(false);
                while (status.State == "sending")
                {
                    progress?.Report(new("sending", status.Bytes, size));
                    status = await PollAsync(transferId, cancellationToken).ConfigureAwait(false);
                }
                if (status.State == "sent" && status.Result != null) return status.Result;
            }
            catch (OperationCanceledException)
            {
                var final = await CancelTransferAsync(transferId).ConfigureAwait(false);
                if (final?.State == "sent" && final.Result != null) return final.Result;
                if (final?.State == "cancelled") throw;
            }
            catch (Exception ex) when (ex is PingVelaException or System.Text.Json.JsonException) { }
            throw new PingVelaException("SEND_UNCONFIRMED");
        }
        finally { await ReleaseTransferAsync(transferId).ConfigureAwait(false); }
    }

    /// <summary>Write the verified chunks at the current position. The caller owns the destination.</summary>
    public async Task<long> DownloadStreamAsync(string key, string id, Stream destination, int index = 0,
        IProgress<TransferProgress>? progress = null, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(destination);
        if (!destination.CanWrite || index < 0) throw new PingVelaException("INVALID_INPUT");
        var status = await CallAsync<Transfer>("downloadStart", new { key, id, index }, cancellationToken).ConfigureAwait(false);
        var transferId = status.TransferId;
        try
        {
            while (status.State == "downloading")
            {
                progress?.Report(new("downloading", status.Bytes, null));
                status = await PollAsync(transferId, cancellationToken).ConfigureAwait(false);
            }
            if (status.State != "ready") throw new PingVelaException(status.Error ?? "DOWNLOAD_CANCELLED");
            if (status.Size is <= 0 or > MaxMedia || status.ChunkSize is <= 0 or > MaxChunk)
                throw new PingVelaException("INVALID_RESPONSE");
            long offset = 0;
            while (offset < status.Size)
            {
                var chunk = await CallAsync<Chunk>("downloadChunk", new { transferId, offset }, cancellationToken).ConfigureAwait(false);
                var data = chunk.Base64;
                if (data == null) throw new PingVelaException("INVALID_RESPONSE");
                try
                {
                    if (chunk.Offset != offset || data.Length != Math.Min(status.ChunkSize, status.Size - offset) ||
                        chunk.Eof != (offset + data.Length == status.Size))
                        throw new PingVelaException("TRANSFER_OFFSET");
                    await destination.WriteAsync(data, cancellationToken).ConfigureAwait(false);
                    offset += data.Length;
                    progress?.Report(new("copying", offset, status.Size));
                }
                finally { Array.Clear(data); }
            }
            return offset;
        }
        finally { if (status.State != "paused") await ReleaseTransferAsync(transferId).ConfigureAwait(false); }
    }

    private async Task<Transfer> PollAsync(string transferId, CancellationToken token)
    {
        await Task.Delay(200, token).ConfigureAwait(false);
        return await CallAsync<Transfer>("transferStatus", new { transferId }, token).ConfigureAwait(false);
    }

    private async Task<Transfer?> CancelTransferAsync(string transferId)
    {
        try
        {
            var status = await CallAsync<Transfer>("transferCancel", new { transferId }).ConfigureAwait(false);
            // Cancellation only signals the worker. Wait briefly for its terminal state.
            for (int i = 0; i < 5 && status.State is "downloading" or "sending"; i++)
                status = await PollAsync(transferId, CancellationToken.None).ConfigureAwait(false);
            return status;
        }
        catch (PingVelaException) { return null; }
    }

    private async Task ReleaseTransferAsync(string transferId)
    {
        try
        {
            await CallAsync<System.Text.Json.JsonElement>("transferClose", new { transferId }).ConfigureAwait(false);
        }
        catch (PingVelaException ex) when (ex.Code == "TRANSFER_STATE")
        {
            await CancelTransferAsync(transferId).ConfigureAwait(false);
            try { await CallAsync<System.Text.Json.JsonElement>("transferClose", new { transferId }).ConfigureAwait(false); }
            catch (PingVelaException) { } // The helper expires abandoned jobs.
        }
        catch (PingVelaException) { } // Preserve the original result on pipe failure.
    }
}
