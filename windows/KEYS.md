# Optional DPAPI master keys

`DpapiMasterKey` protects a random 32-byte key per profile using Windows DPAPI
for the current user. Supply an absolute directory inside the application's
private per-user data directory, with appropriate Windows ACLs.

```csharp
var keys = new DpapiMasterKey(privateDirectory);
byte[] key = keys.LoadOrCreate(profileId); // new history only
try
{
    using var history = new EncryptedHistory(historyPath, profileId.ToString(), key);
}
finally { System.Security.Cryptography.CryptographicOperations.ZeroMemory(key); }
```

For existing history use `Load` and treat null or a DPAPI error as a recovery
failure. Do not silently generate a replacement. Keys are bound to the Windows
user environment and may be inaccessible after a profile reset or migration.
Delete the encrypted history before calling `Delete(profileId)`. There is no
automatic key rotation or recovery.

Run `dotnet run --project windows/PingVela.KeyTests` on Windows for the DPAPI
round trip. Other operating systems skip this test.
