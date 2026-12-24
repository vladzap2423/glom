import Foundation

/// A single Direct lookup result. Confirm only in the same profile and for the same phone.
public struct ContactMatch: Equatable, Sendable {
    public let contactId: String
    public let title: String
}

/// The local conversation opened by a confirmed addContact request.
public struct ContactChat: Equatable, Sendable {
    public let key: String
    public let title: String
}

struct ContactResponse: Decodable {
    let ok: Bool
    let error: String?
    let contactId: String?
    let title: String?
    let key: String?

    func validatedMatch() throws -> ContactMatch {
        guard ok else {
            switch error {
            case "CONTACT_OFFLINE", "CONTACT_LIMIT", "CONTACT_REJECTED", "CONTACT_UNAVAILABLE",
                 "CONTACT_CHANGED", "CONTACT_STORAGE", "INVALID_PHONE", "INVALID_NAME":
                throw PingVelaError(error ?? "INVALID_RESPONSE")
            default: throw PingVelaError("INVALID_RESPONSE")
            }
        }
        guard let contactId, !contactId.isEmpty, let title, !title.isEmpty else {
            throw PingVelaError("INVALID_RESPONSE")
        }
        return ContactMatch(contactId: contactId, title: title)
    }
}
