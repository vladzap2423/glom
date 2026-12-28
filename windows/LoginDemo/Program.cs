using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Glom;

namespace GlomLab;

internal static class Program
{
    [STAThread]
    static void Main()
    {
        ApplicationConfiguration.Initialize();
        try { Run(); }
        catch (Exception ex) {
            MessageBox.Show("Не удалось запустить Glom. Проверьте установку через Start.cmd, доступ к профилю Windows и отсутствие второй копии приложения.\n\n" + ex.GetType().Name,
                "Glom", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    static void Run()
    {
        using var single = new Mutex(true, @"Local\GlomLoginLab-v1", out var owns);
        if (!owns) { MessageBox.Show("Glom уже запущена."); return; }
        var parent = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var previous = Path.Combine(parent, "PingVelaLoginLab");
        var root = Directory.Exists(previous) ? previous : Path.Combine(parent, "GlomLoginLab");
        var dir = Path.Combine(root, "profiles");
        var keys = new DpapiMasterKey(Path.Combine(root,"keys"));
        var id = Guid.Parse("2768083f-0bed-4b86-bf66-555e62644697");
        var key = Directory.Exists(dir) && Directory.EnumerateFileSystemEntries(dir).Any()
            ? keys.Load(id) ?? throw new CryptographicException("Missing key") : keys.LoadOrCreate(id);
        var token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        var home = AppContext.BaseDirectory;
        var start = new ProcessStartInfo(Environment.GetEnvironmentVariable("GLOM_NODE") ?? "node.exe") {
            UseShellExecute = false, RedirectStandardInput = true, RedirectStandardOutput = true,
            StandardInputEncoding = new UTF8Encoding(false), CreateNoWindow = true,
            WorkingDirectory = home
        };
        start.ArgumentList.Add(Path.Combine(home, "host.mjs"));
        var python = Path.GetFullPath(Path.Combine(home,"..",".max-env","Scripts","python.exe"));
        if (File.Exists(python)) start.Environment["GLOM_PYTHON"] = python;
        using var child = new Process { StartInfo = start };
        try {
            child.Start();
            child.StandardInput.WriteLine(JsonSerializer.Serialize(new { dir, key = Convert.ToHexString(key), token }));
            child.StandardInput.Flush();
        } finally { CryptographicOperations.ZeroMemory(key); }
        try {
            var line = child.StandardOutput.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(45)).GetAwaiter().GetResult();
            if (!int.TryParse(line,out int port) || port < 1 || port > 65535) throw new IOException("Host unavailable");
            _ = child.StandardOutput.BaseStream.CopyToAsync(Stream.Null);
            using var api = new GlomClient($"http://127.0.0.1:{port}",token);
            Application.Run(new LoginForm(api));
        } finally {
            child.StandardInput.Close();
            if (!child.WaitForExit(10000)) { child.Kill(true); child.WaitForExit(); }
        }
    }
}
