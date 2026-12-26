# Windows direct provider

This optional .NET 8 library launches one private Go helper per account. The
helper uses the same mobile bridge and encrypted storage implementation for
MAX, WhatsApp and Telegram. It does not expose a server or a GUI.

Place `PingVela.Direct.dll` and `pingvela-direct.exe` from
`releases/WinDirect` in your application's trusted installation directory.
Reference the DLL from your .NET 8 project. Use a stable, private absolute
storage directory and a stable UUID per account. Keep the 32-byte storage key
in your platform's secure key store. Never generate a replacement on every
startup. Clear the caller's key buffer after opening.

```csharp
using PingVela;
using PingVela.Direct;

// Load key from your secure key store and slot from your account settings.
await using var client = await DirectClient.OpenAsync(
    Path.Combine(AppContext.BaseDirectory, "pingvela-direct.exe"),
    Source.MAX, accountDirectory, slot, key);
System.Security.Cryptography.CryptographicOperations.ZeroMemory(key);
var state = await client.AuthAsync(); // Present the returned authentication step to the user.
var chats = await client.ChatsAsync();
```

Wrap opening in a try/finally when clearing a key on failure. Authentication
requires the user's participation. Call `CapabilitiesAsync` before commands.
The typed methods cover provider operations. `CallAsync<T>` accepts the
bridge operation name and a JSON-serializable input object for other bridge
operations. Use EnqueueAsync with a new unique request ID for durable text or a reply.
Retry the same operation with the same request ID if the local response was lost.
OutboxAsync returns the states and MessageId when confirmed by the provider.
CancelQueuedAsync works only before dispatch. If the result is uncertain, check
the conversation before calling ResolveQueuedAsync. Resolution never sends.
An ordinary SendAsync does not enter the queue. Do not use both for one message.

Gateway account management, people and proposals are
not part of this single-account bridge. Cancellation applies while waiting for
the pipe; a dispatched operation is allowed to finish before the next request.
Dispose the client before opening the same slot elsewhere.

The key is sent as 32 raw bytes on the child's redirected stdin before the
JSON-line protocol starts. It is absent from command-line arguments and
environment variables. Protect the executable and directory against tampering.
The helper and client communicate through private redirected pipes. Provider
errors without a stable code are reported as `PROVIDER_ERROR`.

## Telegram

Use a separate slot, directory and storage key for each account. Supply your
own Telegram API credentials from secure storage and an absolute path to a
trusted TDLib shared library matching the helper architecture. The host must
verify the library and its dependencies before loading. Never accept a library
path from a message. The API credentials travel on redirected stdin only.

```csharp
await using var telegram = await DirectClient.OpenTelegramAsync(
    executable, accountDirectory, slot, key, tdlibPath, apiId, apiHash);
```

## Stream attachments

Use a matching helper with chunk support. The caller keeps both streams open.
Upload reads exactly the declared byte count from the current position, including
on non-seekable streams. Download writes from the destination's current position.
Keep partial output for a resumable job until the user discards it. Use a temporary file before replacing an
existing file. The local ceiling is 256 MiB, with service-specific limits.

```csharp
var progress = new Progress<TransferProgress>(p => ShowProgress(p.State, p.Bytes, p.Total));
var sent = await client.UploadStreamAsync(chatKey, "sample.bin", sourceStream,
    byteCount, progress: progress, cancellationToken: token);
long written = await client.DownloadStreamAsync(chatKey, messageId, destinationStream,
    index: 0, progress: progress, cancellationToken: token);
```

Progress counts restart for each phase. Cancellation interrupts local stream
I/O and polling between pipe exchanges. Once sending begins, cancellation can
still return a confirmed result or throw `PingVelaException` with code
`SEND_UNCONFIRMED`. Check the chat before resending. The SDK never retries
the send. Dispose the client after awaiting active transfers.

## Restart recovery and encrypted backups

Reopen the original account and call `ListTransfersAsync()`. For a staging job, call `ResumeUploadAsync` with the original seekable input. For a paused or ready download, pass the partially written file opened for reading and writing to `ResumeDownloadAsync`. The client checks the SHA-256 digest of the local prefix. Use `CancelAndCloseTransferAsync` to discard a job. Resolve `uncertain` from the chat history before attempting another send.

Close the source before `DirectClient.ExportBackupAsync`. Use an independent random 32-byte recovery key. Restore into an unused directory with `DirectClient.RestoreBackupAsync`. Open the Telegram snapshot with `DirectClient.OpenRestoredTelegramAsync`. It works offline and cannot transmit messages. See [BACKUP.md](BACKUP.md).

## Build

On macOS or Linux with Go 1.27+, Zig and .NET 8, run
`windows/Direct/build-cross.sh`. Set `ZIG` to an absolute executable path if
needed. The script cross-compiles the CGO-enabled Windows x64 helper and builds
the managed library. Windows 10/11 x64 provides the Universal CRT imports.
The generated files are local release artifacts and are ignored by Git.

The Windows executable requires testing on Windows before distribution.

## Offline regression on macOS

Run `bash scripts/direct-smoke/check.sh` from the monorepo with Go, Xcode tools
and .NET 8 on PATH. It compiles the real Direct executable and managed client.
A test-only TDJSON library exchanges synthetic messages inside a temporary
directory. It exercises the native boundary, an attachment larger than 24 MiB,
the receipt, profile lock, event cursor, outbox, restart and cleanup. It does
not exercise Telegram servers or a Windows machine.
