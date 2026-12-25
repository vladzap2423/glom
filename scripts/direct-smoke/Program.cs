using PingVela;
using PingVela.Direct;
using System.Security.Cryptography;
using System.Diagnostics;
var root = Path.GetFullPath("./temp");
var slot = Guid.NewGuid();
var key = RandomNumberGenerator.GetBytes(32);
var helper = Path.GetFullPath("../pingvela-direct");
var mock = Path.GetFullPath("./mock.dylib");
Task<DirectClient> Open() => DirectClient.OpenTelegramAsync(helper, root, slot, key, mock, 1, new string('a', 32));
await using (var api = await Open())
{
    if ((await api.AuthAsync()).Step != "ready") throw new Exception("authorization");
    try { await using var b = await Open(); throw new Exception("duplicate open"); } catch (PingVelaException e) when (e.Code == "BUSY") { }
    var cursor = await api.ChangesAsync();
    var chat = (await api.ChatsAsync()).Single();
    if (chat.Title != "Fixture") throw new Exception("chats");
    var data = RandomNumberGenerator.GetBytes(25 * 1024 * 1024 + 79);
    var sw = Stopwatch.StartNew();
    using var src = new MemoryStream(data);
    var receipt = await api.UploadStreamAsync(chat.Key, "isolated.bin", src, data.LongLength);
    if (receipt.Id != "102" || receipt.Receipt != "accepted") throw new Exception("receipt");
    var message = (await api.MessagesAsync(chat.Key)).Single();
    if (message.Id != "102" || message.Files.Single().Size != data.Length) throw new Exception("history");
    using var dst = new MemoryStream();
    var size = await api.DownloadStreamAsync(chat.Key, message.Id, dst);
    if (size != data.Length || !dst.ToArray().SequenceEqual(data)) throw new Exception("stream");
    Console.WriteLine($"streamed and compared {size} bytes in {sw.ElapsedMilliseconds} ms");
    if (!(await api.ChangesAsync(cursor.Cursor)).Changed) throw new Exception("feed");
    await api.EnqueueAsync(new QueueMessage(Guid.NewGuid().ToString(), chat.Key, "fixture"));
    for (int i = 0; i < 100 && (await api.OutboxAsync()).Single().State != "sent"; i++) await Task.Delay(30);
    if ((await api.OutboxAsync()).Single().State != "sent") throw new Exception("outbox");
}
await using (var reopened = await Open())
{
    if ((await reopened.OutboxAsync()).Single().State != "sent") throw new Exception("restart");
}
if (Directory.EnumerateFiles(root, ".pv-stream-*", SearchOption.AllDirectories).Any()) throw new Exception("cleanup");
Console.WriteLine("PASS .NET/Direct/native fixture, scope lock, feed, confirmed outbox, restart, cleanup");
