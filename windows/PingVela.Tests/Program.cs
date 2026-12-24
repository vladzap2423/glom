using System.Net;
using System.Text;
using PingVela;

if (Environment.GetEnvironmentVariable("PV_TEST_URL") is string url)
{
    using var live = new PingVelaClient(url, Environment.GetEnvironmentVariable("PV_TEST_TOKEN")!);
    var scoped = live.Account((await live.ListAsync()).Single().Id);
    Check((await scoped.AuthAsync(AuthOp.Poll)).Step == "keys");
    Check((await scoped.ChangesAsync()).Changed);
    var row = (await scoped.MessagesAsync((await scoped.ChatsAsync()).Single().Key)).Single();
    Check(row.Body == "Привет 🌿" && row.Time == 1700000000000);
    Console.WriteLine("PINGVELA_INTEROP_OK");
}

const string id = "13a3d390-a5e0-4be6-aacb-f5efd0bbd601";
const string prefix = "/gateway/v1/accounts/" + id + "/";
using var handler = new MockHandler();
using var client = new PingVelaClient("http://127.0.0.1:8080/gateway/", "offline-test-token", handler: handler);
var account = client.Account(id);

handler.Expect("/gateway/v1/accounts/list", "{}", """{"data":[]}""");
Check((await client.ListAsync()).Length == 0);
handler.Expect("/gateway/v1/accounts/create", """{"source":"MAX"}""", $$$"""{"data":{"id":"{{{id}}}","source":"MAX"}}""");
Check(await client.CreateAsync(Source.MAX) == new Account(id, Source.MAX));

handler.Expect(prefix + "auth", """{"op":"answer","fields":{"password":"test"}}""",
    """{"data":{"source":"MAX","fields":[{"id":"password","label":"Password"}]}}""");
var auth = await account.AuthAsync(AuthOp.Answer, new Dictionary<string, string> { ["password"] = "test" });
Check(auth.Source == Source.MAX && auth.Fields?.Single().Id == "password");

handler.Expect(prefix + "chats", """{"unread":true,"take":20}""", """{"data":[]}""");
Check((await account.ChatsAsync(new ChatOptions(Unread: true, Take: 20))).Length == 0);
handler.Expect(prefix + "messages", """{"key":"room","before":{"t":10,"row":20}}""",
    """{"data":[{"key":"room","id":"7","time":12,"author":"A","body":"B","cursor":{"t":12,"row":21},"files":[{"index":0,"kind":"document","name":"report","size":null,"duration":2}],"reply":null,"reactions":[],"quote":{"author":"C","body":"D"}}]}""");
var message = (await account.MessagesAsync("room", new MessageOptions(new Cursor(10, 20)))).Single();
Check(message.Files.Single().Kind == AttachmentKind.Document && message.Quote?.Body == "D");

handler.Expect(prefix + "markRead", """{"key":"room","lastId":null,"remote":false}""", """{"data":{"ok":true}}""");
Check((await account.MarkReadAsync("room", null)).Ok);
handler.Expect(prefix + "react", """{"key":"room","id":"7","emoji":"👍"}""", """{"data":{"note":"ok"}}""");
Check((await account.ReactAsync("room", "7", "👍")).Note == "ok");
handler.Expect(prefix + "search", """{"query":"term","take":5}""", """{"data":[]}""");
Check((await account.SearchAsync("term", 5)).Length == 0);
handler.Expect(prefix + "status", "{}", """{"data":[{"source":"MAX","label":"ready","time":null}]}""");
Check((await account.StatusAsync()).Single() == new Status("MAX", "ready", null));
handler.Expect(prefix + "send", """{"key":"room","text":"hello"}""", """{"data":{"note":"sent"}}""");
Check((await account.SendAsync(new SendMessage("room", "hello"))).Note == "sent");
handler.Expect(prefix + "avatar", """{"key":"room"}""", """{"data":{"base64":"YWJj"}}""");
Check((await account.AvatarAsync("room")).Base64 == "YWJj");
handler.Expect(prefix + "download", """{"key":"room","id":"7","index":1}""", """{"data":{"base64":"YWJj"}}""");
Check((await account.DownloadAsync("room", "7", 1)).Base64 == "YWJj");
handler.Expect(prefix + "upload", """{"key":"room","name":"example.txt","base64":"YWJj","caption":"text"}""",
    """{"data":{"note":"uploaded"}}""");
Check((await account.UploadAsync(new UploadMessage("room", "example.txt", "YWJj", "text"))).Note == "uploaded");
handler.Expect("/gateway/v1/accounts/devices", "{}", """{"data":[{"id":"d","name":"Phone","account":"a","writable":true,"expires":123}]}""");
Check((await client.DevicesAsync()).Single().Id == "d");
handler.Expect("/gateway/v1/accounts/issueDevice", """{"name":"Phone","account":"a","writable":true,"expires":123}""",
    """{"data":{"id":"d","name":"Phone","account":"a","writable":true,"expires":123,"token":"secret"}}""");
Check((await client.IssueDeviceAsync(new DeviceInput("Phone", "a", true, 123))).Token == "secret");
handler.Expect("/gateway/v1/accounts/revokeDevice", """{"id":"d"}""", """{"data":{"ok":true}}""");
Check((await client.RevokeDeviceAsync("d")).Ok);
handler.Expect(prefix + "messages", """{"key":"room","fileKind":"sticker"}""", """{"data":[]}""");
Check((await account.MessagesAsync("room", new MessageOptions { FileKind = "sticker" })).Length == 0);
handler.Expect(prefix + "send", """{"key":"room","text":"hi"}""", """{"data":{"note":"ok","id":"m","receipt":"submitted"}}""");
Check((await account.SendAsync(new SendMessage("room", "hi"))).Receipt == "submitted");
handler.Expect("/gateway/v1/accounts/people", "{}", """{"data":[{"id":"p","name":"N","channels":[{"account":"a","key":"k"}]}]}""");
Check((await client.Default.PeopleAsync()).Single().Channels.Single().Key == "k");
handler.Expect(prefix + "enqueue", """{"requestId":"r","key":"k","text":"hi"}""",
    """{"data":{"requestId":"r","key":"k","text":"hi","state":"queued","createdAt":1,"updatedAt":2}}""");
Check((await account.EnqueueAsync(new QueueMessage("r", "k", "hi"))).State == "queued");
handler.Expect(prefix + "command", """{"key":"k","request":{"op":"typing"}}""", """{"data":{"note":"ok"}}""");
Check((await account.CommandAsync("k", Command.Typing())).Note == "ok");
handler.Expect(prefix + "remove", "{}", """{"data":{"ok":true}}""");
Check((await account.RemoveAsync()).Ok);

handler.Expect("/gateway/v1/status", "{}", """{"error":"UNAVAILABLE"}""", HttpStatusCode.ServiceUnavailable);
await ErrorAsync("UNAVAILABLE", 503, () => client.Default.StatusAsync());
handler.Expect(prefix + "status", "{}", "{}", HttpStatusCode.TemporaryRedirect);
await ErrorAsync("NETWORK_ERROR", 0, () => account.StatusAsync());
handler.Expect(prefix + "chats", "{}", """{"data":{}}""");
await ErrorAsync("INVALID_RESPONSE", 200, () => account.ChatsAsync());
handler.Expect(prefix + "remove", "{}", """{"data":{"ok":false}}""");
await ErrorAsync("INVALID_RESPONSE", 200, () => account.RemoveAsync());

await ErrorAsync("INVALID_CONFIG", 0, () => Task.FromResult(new PingVelaClient("http://example.test", "abc")));
await ErrorAsync("INVALID_ACCOUNT", 0, () => Task.FromResult(client.Account("../status")));

using var delayed = new DelayedHandler();
using var timeLimited = new PingVelaClient("https://example.test", "abc", 10, delayed);
await ErrorAsync("TIMEOUT", 0, () => timeLimited.ListAsync());
using var callerCancellation = new CancellationTokenSource();
callerCancellation.Cancel();
try
{
    await timeLimited.ListAsync(callerCancellation.Token);
    throw new Exception("Expected caller cancellation.");
}
catch (OperationCanceledException) { }

Console.WriteLine("PingVela offline HTTP tests passed.");

static void Check(bool value)
{
    if (!value) throw new Exception("Unexpected SDK response.");
}

static async Task ErrorAsync(string code, int status, Func<Task> action)
{
    try
    {
        await action();
        throw new Exception($"Expected {code}.");
    }
    catch (PingVelaException e)
    {
        Check(e.Code == code && e.Status == status);
    }
}

sealed class MockHandler : HttpMessageHandler
{
    private (string Path, string Body, string Response, HttpStatusCode Status)? expected;

    internal void Expect(string path, string body, string response, HttpStatusCode status = HttpStatusCode.OK)
    {
        if (expected is not null) throw new Exception("Unused mock expectation.");
        expected = (path, body, response, status);
    }

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
    {
        var next = expected ?? throw new Exception("Unexpected request.");
        expected = null;
        if (request.RequestUri?.AbsolutePath != next.Path || request.Method != HttpMethod.Post
            || request.Headers.Authorization?.Scheme != "Bearer"
            || request.Headers.Authorization?.Parameter != "offline-test-token"
            || request.Content?.Headers.ContentType?.MediaType != "application/json")
            throw new Exception("Unexpected route, method or headers.");
        var actual = System.Text.Json.Nodes.JsonNode.Parse(await request.Content.ReadAsStringAsync(token));
        var wanted = System.Text.Json.Nodes.JsonNode.Parse(next.Body);
        if (!System.Text.Json.Nodes.JsonNode.DeepEquals(actual, wanted))
            throw new Exception($"Unexpected request body on {next.Path}.");
        return new HttpResponseMessage(next.Status)
        {
            Content = new StringContent(next.Response, Encoding.UTF8, "application/json")
        };
    }
}

sealed class DelayedHandler : HttpMessageHandler
{
    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
    {
        await Task.Delay(Timeout.Infinite, token);
        throw new InvalidOperationException();
    }
}
