using System.Text.Json.Serialization;

namespace PingVela;

[JsonConverter(typeof(JsonStringEnumConverter<Source>))]
public enum Source { Telegram, WhatsApp, MAX }

public enum AuthOp { Begin, Answer, Poll, Forget }

[JsonConverter(typeof(JsonStringEnumConverter<AttachmentKind>))]
public enum AttachmentKind { Photo, Document, Audio, Voice, Video, Sticker }

public sealed record Account(string Id, Source Source);
public sealed record AuthField(string Id, string Label, bool? Optional);
public sealed record AuthState(
    Source? Source, bool? CanQr, string? Note, string? Error, bool? Wait,
    string? Qr, string? Step, IReadOnlyList<AuthField>? Fields)
{
    public string? PairingCode { get; init; }
    public string? VerificationUrl { get; init; }
}

public sealed record Chat(
    string Key, string Source, string Account, string Id, string Title,
    string? Nickname, int? Unread, bool HasGap, string? LastId, long? LastTime,
    string? Preview);

public sealed record Cursor(long T, long Row);
public sealed record Attachment(int Index, AttachmentKind Kind, string Name, long? Size, double Duration, string? MimeType = null);
public sealed record Reaction(string Emoji, int Count);
public sealed record Quote(string Author, string Body);
public sealed record Message(
    string Key, string Id, long Time, string Author, string Body, Cursor Cursor,
    IReadOnlyList<Attachment> Files, string? Reply, IReadOnlyList<Reaction> Reactions, Quote? Quote);

public sealed record Match(
    string Key, string Id, long Time, string Author, string Body,
    string Source, string Account, string Title);

public sealed record Status(string Source, string Label, long? Time);
public sealed record Acknowledgement(bool Ok);
public sealed record NoteResult(string Note)
{
    public string? Id { get; init; }
    public string? Receipt { get; init; }
}
public sealed record Change(string Cursor, bool Changed);
public sealed record MediaResult(string Base64)
{
    public byte[] GetBytes() => Convert.FromBase64String(Base64);
}
public sealed record UploadMessage(string Key, string Name, string Base64, string? Caption = null, string? Reply = null, string? Kind = null, int? Duration = null);

public sealed record ChatOptions(
    string? Source = null, bool? Unread = null, string? Query = null,
    int? Take = null, int? Offset = null);

public sealed record MessageOptions(Cursor? Before = null, string? Query = null, int? Take = null)
{
    public string? FileKind { get; init; }
}
public sealed record SendMessage(string Key, string Text, string? Reply = null);

public sealed class PingVelaException(string code, int status = 0) : Exception(code)
{
    public string Code { get; } = code;
    public int Status { get; } = status;
}

public sealed record QueuedMessage(string RequestId, string Key, string Text, string? Reply,
    string State, long CreatedAt, long UpdatedAt)
{
    public string? MessageId { get; init; }
}
public sealed record QueueMessage(string RequestId, string Key, string Text, string? Reply = null);
public sealed record Channel(string Account, string Key);
public sealed record Person(string Id, string Name, Channel[] Channels);
public sealed record PersonInput(string Name, Channel[] Channels, string? Id = null);
public sealed record Proposal(string Id, string Alias, string Account, string Key, string Text, string? Reply, long Expires);
public sealed record TimelineCursor(long T, long Row, int Channel);
public sealed record TimelineEntry(string Key, string Id, long Time, string Author, string Body,
    Cursor Cursor, Attachment[] Files, string? Reply, Reaction[] Reactions, Quote? Quote, string Account, int Channel);
public sealed record DraftResult(string Text);
public sealed record AlbumFile(string Name, string Base64);

public sealed class Command
{
    private Command(string op) { Op = op; }
    public string Op { get; }
    public string? Id { get; private init; }
    public string? Text { get; private init; }
    public string? To { get; private init; }
    public double? Latitude { get; private init; }
    public double? Longitude { get; private init; }
    public string? Name { get; private init; }
    public string? Phone { get; private init; }
    public AlbumFile[]? Files { get; private init; }
    public static Command Edit(string id, string text) => new("edit") { Id = id, Text = text };
    public static Command Pin(string id) => new("pin") { Id = id };
    public static Command DeleteMessage(string id) => new("deleteMessage") { Id = id };
    public static Command Forward(string id, string to) => new("forward") { Id = id, To = to };
    public static Command Typing() => new("typing");
    public static Command SendLocation(double latitude, double longitude) =>
        new("sendLocation") { Latitude = latitude, Longitude = longitude };
    public static Command SendContact(string name, string phone) => new("sendContact") { Name = name, Phone = phone };
    public static Command SendAlbum(params AlbumFile[] files) => new("sendAlbum") { Files = files };
}


public sealed record Device(string Id, string Name, string Account, bool Writable, long Expires);
public sealed record DeviceInput(string Name, string Account, bool Writable, long Expires);
public sealed record IssuedDevice(string Id, string Name, string Account, bool Writable, long Expires, string Token);
