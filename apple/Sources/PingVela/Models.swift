import Foundation

public struct Chat: Codable, Equatable, Sendable {
    public let key: String
    public let source: String
    public let account: String
    public let id: String
    public let title: String
    public let nickname: String?
    public let unread: Int?
    public let hasGap: Bool
    public let lastId: String?
    public let lastTime: Int64?
    public let preview: String?
}

public struct Cursor: Codable, Equatable, Sendable {
    public let t: Int64
    public let row: Int64
    public init(t: Int64, row: Int64) { self.t = t; self.row = row }
}

public struct Attachment: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case photo, document, audio, voice, video, sticker
    }
    public let index: Int
    public let kind: Kind
    public let name: String
    public let size: Int64?
    public let duration: Double
    public let mimeType: String?
    public let transient: Bool?
}

public struct Reaction: Codable, Equatable, Sendable {
    public let emoji: String
    public let count: Int
}

public struct Quote: Codable, Equatable, Sendable {
    public let author: String
    public let body: String
}

public struct Message: Codable, Equatable, Sendable {
    public let key: String
    public let id: String
    public let time: Int64
    public let author: String
    public let body: String
    public let cursor: Cursor
    public let files: [Attachment]
    public let reply: String?
    public let reactions: [Reaction]
    public let quote: Quote?
    public let delivery: String?
    public let forwarded: Bool?
}

public struct Match: Codable, Equatable, Sendable {
    public let key: String
    public let id: String
    public let time: Int64
    public let author: String
    public let body: String
    public let source: String
    public let account: String
    public let title: String
}

public struct SourceStatus: Codable, Equatable, Sendable {
    public let connected: Bool?
    public let disconnect: String?
    public let heartbeat: Bool?
    public let source: String
    public let label: String
    public let time: Int64?
}

public struct Account: Codable, Equatable, Sendable {
    public let id: String
    public let source: String
}

public enum AuthOperation: String, Codable, Sendable {
    case begin, answer, poll, forget
}

public struct AuthState: Codable, Equatable, Sendable {
    public struct Field: Codable, Equatable, Sendable {
        public let id: String
        public let label: String
        public let optional: Bool?
    }
    public let canQr: Bool?
    public let note: String?
    public let error: String?
    public let wait: Bool?
    public let qr: String?
    public let pairingCode: String?
    /// MAX code challenge information. None of these fields implies delivery.
    public let codeLength: Int?
    public let retryAfterMs: Int64?
    public let requestCountLeft: Int?
    public let resent: Bool?
    public let verificationUrl: String?
    public let step: String?
    public let fields: [Field]?
    public let source: String?
}

public struct Note: Codable, Equatable, Sendable {
    public enum Receipt: String, Codable, Sendable { case submitted, accepted }
    public let note: String
    public let id: String?
    public let receipt: Receipt?
    public init(note: String, id: String? = nil, receipt: Receipt? = nil) {
        self.note = note; self.id = id; self.receipt = receipt
    }
}

public struct Acknowledgement: Codable, Equatable, Sendable {
    public let ok: Bool
    public init(ok: Bool) { self.ok = ok }
}

public struct ChatOptions: Codable, Sendable {
    public var source: String?
    public var unread: Bool?
    public var query: String?
    public var take: Int?
    public var offset: Int?
    public init(source: String? = nil, unread: Bool? = nil, query: String? = nil, take: Int? = nil, offset: Int? = nil) {
        self.source = source; self.unread = unread; self.query = query; self.take = take; self.offset = offset
    }
}

public struct BinaryPayload: Codable, Equatable, Sendable {
    public let base64: String
    public var data: Data? { Data(base64Encoded: base64) }
}

public enum UploadKind: String, Codable, Sendable {
    case photo, audio, voice, document, video, sticker, animation
}

public struct Changes: Codable, Equatable, Sendable {
    public let cursor: String
    public let changed: Bool
}

/// Direct change notifications invalidate cached rows. A missing reset flag means
/// that the peer predates detailed notifications and needs a complete refresh.
public struct ChangeBatch: Codable, Equatable, Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public let kind: String
        public let key: String?
    }
    public let cursor: String
    public let changed: Bool
    public let reset: Bool?
    public let events: [Event]?

    /// nil means reload the list. An empty array means nothing changed.
    public var affectedChatKeys: [String]? {
        if reset == true { return nil }
        guard changed else { return [] }
        guard reset == false, let events, !events.isEmpty, events.count <= 256 else { return nil }
        var keys = [String]()
        var seen = Set<String>()
        for event in events {
            guard ["chat", "messages", "read", "draft"].contains(event.kind),
                  let key = event.key, !key.isEmpty, key.utf8.count <= 2048 else { return nil }
            if seen.insert(key).inserted { keys.append(key) }
            if keys.count > 64 { return nil }
        }
        return keys
    }
}

public struct QueuedMessage: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable { case queued, sending, sent, uncertain, cancelled }
    public let requestId: String
    public let key: String
    public let text: String
    public let reply: String?
    public let state: State
    public let messageId: String?
    public let createdAt: Int64
    public let updatedAt: Int64
}
public struct Channel: Codable, Equatable, Sendable {
    public let account: String
    public let key: String
    public init(account: String, key: String) { self.account = account; self.key = key }
}
public struct Person: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let channels: [Channel]
}
public struct PersonInput: Encodable, Sendable {
    public let id: String?
    public let name: String
    public let channels: [Channel]
    public init(id: String? = nil, name: String, channels: [Channel]) {
        self.id = id; self.name = name; self.channels = channels
    }
}
public struct Proposal: Codable, Equatable, Sendable {
    public let id: String
    public let alias: String
    public let account: String
    public let key: String
    public let text: String
    public let reply: String?
    public let expires: Int64
}
public struct TimelineEntry: Decodable, Sendable {
    public let message: Message
    public let account: String
    public let channel: Int
    private enum CodingKeys: String, CodingKey { case account, channel }
    public init(from decoder: Decoder) throws {
        message = try Message(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        account = try c.decode(String.self, forKey: .account)
        channel = try c.decode(Int.self, forKey: .channel)
    }
}
public struct TimelineCursor: Codable, Sendable {
    public let t: Int64
    public let row: Int64
    public let channel: Int
    public init(t: Int64, row: Int64, channel: Int) { self.t = t; self.row = row; self.channel = channel }
}
public enum Command: Encodable, Sendable {
    case edit(id: String, text: String)
    case pin(id: String)
    case deleteMessage(id: String)
    case forward(id: String, to: String)
    case typing
    case sendLocation(latitude: Double, longitude: Double)
    case sendContact(name: String, phone: String)
    case sendAlbum(files: [AlbumFile])
    public struct AlbumFile: Codable, Sendable {
        public let name: String
        public let base64: String
        public init(name: String, base64: String) { self.name = name; self.base64 = base64 }
    }
    private enum Keys: String, CodingKey { case op, id, text, to, latitude, longitude, name, phone, files }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case let .edit(id, text):
            try c.encode("edit", forKey: .op); try c.encode(id, forKey: .id); try c.encode(text, forKey: .text)
        case let .pin(id):
            try c.encode("pin", forKey: .op); try c.encode(id, forKey: .id)
        case let .deleteMessage(id):
            try c.encode("deleteMessage", forKey: .op); try c.encode(id, forKey: .id)
        case let .forward(id, to):
            try c.encode("forward", forKey: .op); try c.encode(id, forKey: .id); try c.encode(to, forKey: .to)
        case .typing: try c.encode("typing", forKey: .op)
        case let .sendLocation(lat, lon):
            try c.encode("sendLocation", forKey: .op); try c.encode(lat, forKey: .latitude); try c.encode(lon, forKey: .longitude)
        case let .sendContact(name, phone):
            try c.encode("sendContact", forKey: .op); try c.encode(name, forKey: .name); try c.encode(phone, forKey: .phone)
        case let .sendAlbum(files):
            try c.encode("sendAlbum", forKey: .op); try c.encode(files, forKey: .files)
        }
    }
}


public struct Device: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let account: String
    public let writable: Bool
    public let expires: Int64
}
public struct DeviceInput: Encodable, Sendable {
    public let name: String
    public let account: String
    public let writable: Bool
    public let expires: Int64
    public init(name: String, account: String, writable: Bool, expires: Int64) {
        self.name = name; self.account = account; self.writable = writable; self.expires = expires
    }
}
public struct IssuedDevice: Decodable, Sendable {
    public let id: String
    public let name: String
    public let account: String
    public let writable: Bool
    public let expires: Int64
    public let token: String
}
public enum FileKind: String, Codable, Sendable {
    case any, photo, document, audio, voice, video, sticker
}
