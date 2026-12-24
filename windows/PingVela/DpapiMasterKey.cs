using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace PingVela;

/// <summary>Protects per-profile keys with Windows DPAPI for the current user.</summary>
public sealed class DpapiMasterKey
{
    private readonly string directory;
    private const int UiForbidden = 1;

    public DpapiMasterKey(string directory)
    {
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException("DPAPI requires Windows.");
        ArgumentException.ThrowIfNullOrWhiteSpace(directory);
        if (!Path.IsPathFullyQualified(directory)) throw new ArgumentException("Use an absolute private directory.");
        this.directory = Path.GetFullPath(directory);
        Directory.CreateDirectory(this.directory);
    }

    private string FilePath(Guid profile)
    {
        if (profile == Guid.Empty) throw new ArgumentException("Invalid profile.");
        return Path.Combine(directory, profile.ToString("D") + ".dpapi");
    }

    public byte[]? Load(Guid profile)
    {
        var path = FilePath(profile);
        byte[] wrapped;
        try { wrapped = File.ReadAllBytes(path); }
        catch (FileNotFoundException) { return null; }
        var key = Transform(wrapped, profile, false);
        if (key.Length != 32)
        {
            CryptographicOperations.ZeroMemory(key);
            throw new CryptographicException("Invalid history key.");
        }
        return key;
    }

    public byte[] LoadOrCreate(Guid profile)
    {
        var existing = Load(profile);
        if (existing is not null) return existing;
        var path = FilePath(profile);
        var key = RandomNumberGenerator.GetBytes(32);
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            var wrapped = Transform(key, profile, true);
            using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                stream.Write(wrapped);
                stream.Flush(flushToDisk: true);
            }
            try { File.Move(temporary, path, overwrite: false); }
            catch (IOException) when (File.Exists(path))
            {
                CryptographicOperations.ZeroMemory(key);
                return Load(profile) ?? throw new IOException("History key unavailable.");
            }
            return key;
        }
        catch
        {
            CryptographicOperations.ZeroMemory(key);
            throw;
        }
        finally { File.Delete(temporary); }
    }

    /// <summary>Permanently removes the protected key after history is deleted.</summary>
    public void Delete(Guid profile) => File.Delete(FilePath(profile));

    [StructLayout(LayoutKind.Sequential)]
    private struct Blob { public int Size; public IntPtr Data; }

    [DllImport("crypt32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(ref Blob input, string description, ref Blob entropy,
        IntPtr reserved, IntPtr prompt, int flags, out Blob output);

    [DllImport("crypt32.dll", ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(ref Blob input, IntPtr description, ref Blob entropy,
        IntPtr reserved, IntPtr prompt, int flags, out Blob output);

    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr memory);

    private static Blob Allocate(byte[] bytes)
    {
        var ptr = Marshal.AllocHGlobal(bytes.Length);
        Marshal.Copy(bytes, 0, ptr, bytes.Length);
        return new Blob { Size = bytes.Length, Data = ptr };
    }

    private static void Clear(IntPtr data, int length)
    {
        if (data == IntPtr.Zero) return;
        for (int i = 0; i < length; i++) Marshal.WriteByte(data, i, 0);
    }

    private static byte[] Transform(byte[] input, Guid profile, bool protect)
    {
        var entropyBytes = SHA256.HashData(Encoding.UTF8.GetBytes("io.pingvela.history-key.v1:" + profile.ToString("D")));
        var source = Allocate(input);
        var entropy = Allocate(entropyBytes);
        var output = new Blob();
        try
        {
            bool ok = protect
                ? CryptProtectData(ref source, "PingVela history key", ref entropy, IntPtr.Zero, IntPtr.Zero, UiForbidden, out output)
                : CryptUnprotectData(ref source, IntPtr.Zero, ref entropy, IntPtr.Zero, IntPtr.Zero, UiForbidden, out output);
            if (!ok) throw new CryptographicException("DPAPI operation failed.", Marshal.GetExceptionForHR(Marshal.GetHRForLastWin32Error()));
            var result = new byte[output.Size];
            Marshal.Copy(output.Data, result, 0, result.Length);
            return result;
        }
        finally
        {
            Clear(source.Data, source.Size);
            Marshal.FreeHGlobal(source.Data);
            Marshal.FreeHGlobal(entropy.Data);
            Clear(output.Data, output.Size);
            if (output.Data != IntPtr.Zero) LocalFree(output.Data);
        }
    }
}
