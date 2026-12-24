using PingVela;

if (!OperatingSystem.IsWindows())
{
    Console.WriteLine("DPAPI test requires Windows.");
    return;
}
var directory = Path.Combine(Path.GetTempPath(), "pingvela-keys-" + Guid.NewGuid());
try
{
    var store = new DpapiMasterKey(directory);
    var profile = Guid.NewGuid();
    if (store.Load(profile) != null) throw new Exception("Unexpected existing key.");
    var key = store.LoadOrCreate(profile);
    if (key.Length != 32 || !key.SequenceEqual(store.LoadOrCreate(profile))) throw new Exception("Key mismatch.");
    var other = Guid.NewGuid();
    if (key.SequenceEqual(store.LoadOrCreate(other))) throw new Exception("Keys must differ.");
    store.Delete(profile);
    if (store.Load(profile) != null) throw new Exception("Key was not deleted.");
    Console.WriteLine("DPAPI round trip passed.");
}
finally { if (Directory.Exists(directory)) Directory.Delete(directory, recursive: true); }
