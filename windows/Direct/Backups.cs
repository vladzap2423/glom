using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace PingVela.Direct;

public sealed partial class DirectClient
{
    /// <summary>Close the profile first. Store the independent recovery key in a protected vault.</summary>
    public static async Task ExportBackupAsync(string executable, string source, string directory, Guid slot,
        string file, byte[] key, byte[] recoveryKey)
    {
        ArgumentNullException.ThrowIfNull(key);
        if (key.Length != 32) throw new PingVelaException("INVALID_CONFIG");
        await BackupAsync(executable, source, directory, slot, file, key, recoveryKey).ConfigureAwait(false);
    }

    /// <summary>Restore into an unused slot directory. Protect and clear the returned profile key.</summary>
    public static Task<byte[]> RestoreBackupAsync(string executable, string source, string directory, Guid slot,
        string file, byte[] recoveryKey) =>
        BackupAsync(executable, source, directory, slot, file, null, recoveryKey);

    private static async Task<byte[]> BackupAsync(string executable, string source, string directory, Guid slot,
        string file, byte[]? profileKey, byte[] recoveryKey)
    {
        if (recoveryKey is not { Length: 32 } || !Path.IsPathFullyQualified(directory) ||
            !Path.IsPathFullyQualified(executable) || !Path.IsPathFullyQualified(file))
            throw new PingVelaException("INVALID_CONFIG");
        var request = JsonSerializer.SerializeToUtf8Bytes(new {
            op = profileKey == null ? "restore" : "export", source, dir = directory, slot = slot.ToString("D"), file
        });
        if (request.Length >= 65536) throw new PingVelaException("INVALID_CONFIG");
        var start = new ProcessStartInfo(executable, "--backup")
        {
            UseShellExecute = false, CreateNoWindow = true,
            RedirectStandardInput = true, RedirectStandardOutput = true, RedirectStandardError = true
        };
        using var child = Process.Start(start) ?? throw new PingVelaException("PROCESS_ERROR");
        var response = new byte[67];
        try
        {
            await using (var pipe = child.StandardInput.BaseStream)
            {
                await pipe.WriteAsync(recoveryKey).ConfigureAwait(false);
                await pipe.WriteAsync(profileKey ?? new byte[32]).ConfigureAwait(false);
                await pipe.WriteAsync(request).ConfigureAwait(false);
            }
            int count = 0;
            while (count < response.Length)
            {
                int n = await child.StandardOutput.BaseStream.ReadAsync(response.AsMemory(count)).ConfigureAwait(false);
                if (n == 0) break;
                count += n;
            }
            if (count == response.Length) throw new PingVelaException("INVALID_RESPONSE");
            await child.WaitForExitAsync().ConfigureAwait(false);
            if (response[0] == '-' && count > 1)
            {
                var code = Encoding.ASCII.GetString(response, 1, count - 1);
                if (code.All(ch => char.IsAsciiLetterUpper(ch) || char.IsAsciiDigit(ch) || ch == '_'))
                    throw new PingVelaException(code);
            }
            if (child.ExitCode != 0 || response[0] != '+' || count != (profileKey == null ? 33 : 1))
                throw new PingVelaException("BACKUP_FAILED");
            return response[1..count];
        }
        finally
        {
            CryptographicOperations.ZeroMemory(response);
            if (!child.HasExited) { try { child.Kill(); } catch (InvalidOperationException) { } }
        }
    }
}
