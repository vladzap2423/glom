using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using PingVela;

// Temporary integration test. For a real app use a persistent directory and
// a stable master key protected by Windows DPAPI. Never replace a lost key.
var dir = Directory.CreateTempSubdirectory("pingvela-demo-");
var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
var start = new ProcessStartInfo("node") {
    UseShellExecute = false, RedirectStandardInput = true, RedirectStandardOutput = true,
    StandardInputEncoding = new UTF8Encoding(false), CreateNoWindow = true
};
start.ArgumentList.Add(Path.Combine(AppContext.BaseDirectory, "host.mjs"));
using var child = Process.Start(start) ?? throw new Exception("Install Node.js");
try {
    await child.StandardInput.WriteLineAsync(JsonSerializer.Serialize(new {
        dir = dir.FullName, key = Convert.ToHexString(RandomNumberGenerator.GetBytes(32)), token
    }));
    var line = await child.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(30));
    if (!int.TryParse(line, out int port) || port < 1 || port > 65535)
        throw new Exception("Gateway failed to start. Check npm ci.");
    using var api = new PingVelaClient($"http://127.0.0.1:{port}", token);
    var slot = await api.CreateAsync(Source.Telegram);
    var accounts = await api.ListAsync();
    if (accounts.Length != 1 || accounts[0].Id != slot.Id) throw new Exception("Profile mismatch");
    var state = await api.Account(slot.Id).AuthAsync();
    if (state.Step != "keys") throw new Exception("Unexpected initial state");
    Console.WriteLine("OK: .NET -> PingVela -> local profile. No messages sent.");
    if (args.Contains("--qr")) {
        foreach (var source in new[] { Source.MAX, Source.WhatsApp }) {
            var profile = await api.CreateAsync(source);
            var account = api.Account(profile.Id);
            var login = await account.AuthAsync(AuthOp.Begin);
            for (int i = 0; i < 45 && login.Qr == null && login.Error == null; i++) {
                await Task.Delay(1000);
                login = await account.AuthAsync(AuthOp.Poll);
            }
            if (login.Qr?.StartsWith("data:image/png;base64,") != true) {
                Console.WriteLine($"{source}: QR unavailable");
                Environment.ExitCode = 1;
            } else Console.WriteLine($"{source}: QR received");
        }
    }
} finally {
    child.StandardInput.Close();
    if (!child.WaitForExit(10000)) { child.Kill(true); child.WaitForExit(); }
    dir.Delete(true);
}
