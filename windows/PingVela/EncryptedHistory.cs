using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace PingVela;

/// <summary>Account-scoped storage backed by the native PingVela SQLCipher library.</summary>
public sealed class EncryptedHistory : SafeHandleZeroOrMinusOneIsInvalid
{
    private const string Library = "pingvela_core";
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern uint pv_core_abi_version();
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern int pv_core_open([MarshalAs(UnmanagedType.LPUTF8Str)] string path,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string account, byte[] key, out IntPtr core);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern IntPtr pv_core_call(EncryptedHistory core, [MarshalAs(UnmanagedType.LPUTF8Str)] string request);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pv_core_free(IntPtr result);
    [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
    private static extern void pv_core_close(IntPtr core);
    public EncryptedHistory(string path, string account, byte[] key) : base(true)
    {
        ArgumentException.ThrowIfNullOrEmpty(path);
        ArgumentException.ThrowIfNullOrEmpty(account);
        if (path.Contains('\0') || account.Contains('\0') || key?.Length != 32)
            throw new ArgumentException("Invalid storage parameters");
        if (pv_core_abi_version() != 1 || pv_core_open(path, account, key, out var core) != 0)
            throw new IOException("Cannot open encrypted history");
        SetHandle(core);
    }
    public string Call(string json)
    {
        ArgumentException.ThrowIfNullOrEmpty(json);
        if (json.Contains('\0')) throw new ArgumentException("Invalid request");
        var result = pv_core_call(this, json);
        try { return Marshal.PtrToStringUTF8(result) ?? throw new IOException("Storage error"); }
        finally { pv_core_free(result); }
    }
    protected override bool ReleaseHandle() { pv_core_close(handle); return true; }
}
