// Exercise the shipped .NET API through a real helper subprocess. No network login or owner data.
using PingVela;
using PingVela.Direct;
using System.Security.Cryptography;

if (args.Length != 1) throw new ArgumentException("Expected path to pingvela-direct");
var helper = Path.GetFullPath(args[0]);
var root = Directory.CreateTempSubdirectory("pingvela-profiles-").FullName;
var live = Path.Combine(root, "Данные клиента");
var offline = Path.Combine(root, "recovered");
var sessions = new List<DirectClient>();
try
{
    foreach (var source in new[] { Source.MAX, Source.MAX, Source.WhatsApp, Source.WhatsApp })
    {
        var slot = Guid.NewGuid();
        var key = RandomNumberGenerator.GetBytes(32);
        var recovery = RandomNumberGenerator.GetBytes(32);
        var archive = Path.Combine(root, $"{slot:D}.pvmb");
        await using (var first = await DirectClient.OpenAsync(helper, source, live, slot, key))
        {
            if ((await first.ChatsAsync()).Length != 0) throw new Exception("Fresh profile not empty");
            try
            {
                await using var duplicate = await DirectClient.OpenAsync(helper, source, live, slot, key);
                throw new Exception("Concurrent profile writer");
            }
            catch (PingVelaException e) when (e.Code == "BUSY") {}
        }
        await DirectClient.ExportBackupAsync(helper, source.ToString(), live, slot, archive, key, recovery);
        var restored = await DirectClient.RestoreBackupAsync(helper, source.ToString(), offline, slot, archive, recovery);
        if (!CryptographicOperations.FixedTimeEquals(key, restored)) throw new Exception("Backup key mismatch");
        await using (var reader = await DirectClient.OpenAsync(helper, source, offline, slot, restored))
        {
            if ((await reader.ChatsAsync()).Length != 0) throw new Exception("Unexpected archive data");
            try { await reader.AuthAsync(); throw new Exception("Archive allowed login"); }
            catch (PingVelaException e) when (e.Code == "RESTORED_READ_ONLY") {}
        }
        try
        {
            await using var wrong = await DirectClient.OpenAsync(helper, source, live, slot, RandomNumberGenerator.GetBytes(32));
            throw new Exception("Wrong key accepted");
        }
        catch (PingVelaException e) when (e.Code is "OPEN_FAILED" or "STORAGE_ERROR") {}
        var current = await DirectClient.OpenAsync(helper, source, live, slot, key);
        sessions.Add(current);
        CryptographicOperations.ZeroMemory(key);
        CryptographicOperations.ZeroMemory(restored);
        CryptographicOperations.ZeroMemory(recovery);
        var state = await current.AuthAsync(fields: new Dictionary<string, string> { ["method"] = "phone" });
        if (state.Step != "phone" || state.Qr != null || state.PairingCode != null || state.Error != null)
            throw new Exception("Unexpected offline login step");
        if ((await current.StatusAsync()).First().Source != source.ToString()) throw new Exception("Provider mismatch");
        Console.WriteLine($"PASS {source}: locking, backup, read-only restore, restart, phone form");
    }
    foreach (var session in sessions)
        if ((await session.ListTransfersAsync()).Length != 0) throw new Exception("Unexpected transfer");
    Console.WriteLine($"PASS {sessions.Count} independent profiles on {System.Runtime.InteropServices.RuntimeInformation.OSDescription}");
}
finally
{
    foreach (var session in sessions) await session.DisposeAsync();
    Directory.Delete(root, true);
}
