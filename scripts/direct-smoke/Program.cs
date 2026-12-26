using PingVela;
using PingVela.Direct;
using System.Security.Cryptography;
using System.Diagnostics;
var data = RandomNumberGenerator.GetBytes(25 * 1024 * 1024 + 79);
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
    var staged = await api.CallAsync<TransferInfo>("uploadStart", new { key = chat.Key, name = "resume.bin", size = data.Length });
    await api.CallAsync<TransferInfo>("uploadChunk", new { staged.TransferId, offset = 0, base64 = Convert.ToBase64String(data, 0, 34321) });
    const string queuedText = "Привет 🌿";
    await api.EnqueueAsync(new QueueMessage(Guid.NewGuid().ToString(), chat.Key, queuedText));
    for (int i = 0; i < 100 && (await api.OutboxAsync()).Single().State != "sent"; i++) await Task.Delay(30);
    if ((await api.OutboxAsync()).Single().State != "sent") throw new Exception("outbox");
    if ((await api.OutboxAsync()).Single().Text != queuedText) throw new Exception("outbox UTF-8");
}
await using (var reopened = await Open())
{
    if ((await reopened.OutboxAsync()).Single().State != "sent") throw new Exception("restart");
    var staged = (await reopened.ListTransfersAsync()).Single();
    if (staged.Bytes != 34321 || staged.State != "staging") throw new Exception("staging checkpoint");
    using var changed = new MemoryStream(new byte[data.Length]);
    try { await reopened.ResumeUploadAsync(staged.TransferId, changed); throw new Exception("source changed"); }
    catch (PingVelaException e) when (e.Code is "TRANSFER_OFFSET" or "TRANSFER_PREFIX_MISMATCH" or "ATTACHMENT_CHANGED") { }
    var sent = await reopened.ResumeUploadAsync(staged.TransferId, new MemoryStream(data));
    if (sent.Receipt != "accepted") throw new Exception("resume upload");
    var job = await reopened.CallAsync<TransferInfo>("downloadStart", new { key = staged.Key, id = sent.Id });
    for(int i=0; i<500 && job.State=="downloading"; i++) {
        await Task.Delay(20);
        job = await reopened.CallAsync<TransferInfo>("transferStatus",new { job.TransferId });
    }
    if(job.State!="ready" || job.Size!=data.Length) throw new Exception("ready checkpoint: "+job.State);
}
await using (var again = await Open())
{
    var job = (await again.ListTransfersAsync()).Single();
    using var partial = new MemoryStream();
    partial.Write(data, 0, 7521);
    await again.ResumeDownloadAsync(job.TransferId, partial);
    if(!partial.ToArray().SequenceEqual(data)) throw new Exception("resume download");
}
var archive = Path.GetFullPath("fixture.pvmb");
var restoreRoot = Path.GetFullPath("restored");
var recovery = RandomNumberGenerator.GetBytes(32);
await DirectClient.ExportBackupAsync(helper,"Telegram",root,slot,archive,key,recovery);
var restored = await DirectClient.RestoreBackupAsync(helper,"Telegram",restoreRoot,slot,archive,recovery);
if (!CryptographicOperations.FixedTimeEquals(key,restored)) throw new Exception("restored key");
await using (var offline = await DirectClient.OpenRestoredTelegramAsync(helper,restoreRoot,slot,restored))
{
    var chat = (await offline.ChatsAsync()).Single();
    var msg = (await offline.MessagesAsync(chat.Key)).Single();
    using var dst = new MemoryStream();
    await offline.DownloadStreamAsync(chat.Key,msg.Id,dst);
    if(!dst.ToArray().SequenceEqual(data)) throw new Exception("archive media");
    Console.WriteLine("PASS upload + download recovery, encrypted Telegram export and offline restore");
}
if (Directory.EnumerateFiles(root, ".pv-stream-*", SearchOption.AllDirectories).Any()) throw new Exception("cleanup");
Console.WriteLine("PASS .NET/Direct/native fixture, scope lock, feed, confirmed outbox, restart, cleanup");
