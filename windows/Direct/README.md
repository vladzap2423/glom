# Windows direct provider

This optional .NET 8 library launches one private Go helper per account. The
helper uses the same mobile bridge and encrypted storage implementation. MAX
and WhatsApp are supported. It does not expose a server or a GUI.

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

## Build

On macOS or Linux with Go 1.27+, Zig and .NET 8, run
`windows/Direct/build-cross.sh`. Set `ZIG` to an absolute executable path if
needed. The script cross-compiles the CGO-enabled Windows x64 helper and builds
the managed library. Windows 10/11 x64 provides the Universal CRT imports.
The generated files are local release artifacts and are ignored by Git.

The Windows executable requires testing on Windows before distribution.
