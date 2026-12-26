// Add this file to the application target alongside PingVelaMobile.xcframework.
import Foundation
import PingVela
import PingVelaMobile

private final class BoundMobileClient: MobileBridgeClient, @unchecked Sendable {
    private let client: PVBridgeClient
    init(_ client: PVBridgeClient) { self.client = client }

    func call(_ operation: String, inputJSON: String) throws -> String {
        var error: NSError?
        let result = client.call(operation, inputJSON: inputJSON, error: &error)
        if let error {
            throw GoBridgeTransport.bridgeFailure(operation: operation, code: error.localizedDescription)
        }
        return result
    }

    func close() throws {
        do { try client.close() }
        catch { throw PingVelaError("BRIDGE_ERROR") }
    }
}

public extension GoBridgeTransport {
    /// Opens a Telegram profile restored from backup without starting TDLib authorization.
    static func openRestoredTelegram(directory: URL, slot: UUID, key: Data) throws -> GoBridgeTransport {
        guard directory.isFileURL, directory.path.hasPrefix("/"), key.count == 32,
              slot.uuidString != "00000000-0000-0000-0000-000000000000" else {
            throw PingVelaError("INVALID_CONFIG")
        }
        var error: NSError?
        guard let client = PVBridgeOpen("Telegram", directory.path, slot.uuidString.lowercased(), key, &error), error == nil else {
            let code = error?.localizedDescription ?? ""
            throw PingVelaError(["INVALID_CONFIG", "STORAGE_ERROR", "RESTORED_READ_ONLY"].contains(code) ? code : "BRIDGE_ERROR")
        }
        return try GoBridgeTransport(provider: .telegram, slot: slot, client: BoundMobileClient(client))
    }

    /// Use a signed TDLib from the host application bundle. Run outside the main actor.
    static func openTelegram(directory: URL, slot: UUID, key: Data, library: URL,
                             apiID: Int32, apiHash: String) throws -> GoBridgeTransport {
        guard directory.isFileURL, directory.path.hasPrefix("/"), library.isFileURL,
              library.path.hasPrefix("/"), !library.path.contains("\0"), key.count == 32,
              slot.uuidString != "00000000-0000-0000-0000-000000000000", apiID > 0,
              apiHash.utf8.count == 32, apiHash.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw PingVelaError("INVALID_CONFIG")
        }
        var error: NSError?
        guard let client = PVBridgeOpenTelegram(directory.path, slot.uuidString.lowercased(), key,
                                               library.path, Int64(apiID), apiHash, &error) else {
            let code = error?.localizedDescription ?? ""
            let allowed = ["INVALID_CONFIG", "TDLIB_UNAVAILABLE", "BUSY", "STORAGE_ERROR",
                           "RESTORED_READ_ONLY", "API_ID_INVALID", "TELEGRAM_INIT"]
            throw PingVelaError(allowed.contains(code) ? code : "BRIDGE_ERROR")
        }
        return try GoBridgeTransport(provider: .telegram, slot: slot, client: BoundMobileClient(client))
    }

    static func openMobile(provider: MobileProvider, directory: URL, slot: UUID, key: Data) throws -> GoBridgeTransport {
        try GoBridgeTransport(provider: provider, directory: directory, slot: slot, key: key) {
            source, dir, slot, key in
            var error: NSError?
            guard let client = PVBridgeOpen(source, dir, slot, key, &error), error == nil else {
                throw PingVelaError("BRIDGE_ERROR")
            }
            return BoundMobileClient(client)
        }
    }
}

/// Synchronous file operations. Run off the main actor with the profile closed.
public enum MobileBackup {
    public static func exportProfile(provider: MobileProvider, root: URL, slot: UUID, archive: URL,
                                     profileKey: Data, recoveryKey: Data) throws {
        var error: NSError?
        guard root.isFileURL, archive.isFileURL,
              PVBridgeExportBackup(provider.rawValue, root.path, slot.uuidString.lowercased(), archive.path,
                                   profileKey, recoveryKey, &error), error == nil else {
            throw PingVelaError("BACKUP_EXPORT_FAILED")
        }
    }

    /// Returns the recovered key for KeychainMasterKey.importKey.
    public static func restore(provider: MobileProvider, root: URL, slot: UUID, archive: URL,
                               recoveryKey: Data) throws -> Data {
        var error: NSError?
        let id = slot.uuidString.lowercased()
        guard root.isFileURL, archive.isFileURL,
              let key = PVBridgeBackupProfileKey(provider.rawValue, id, archive.path, recoveryKey, &error),
              error == nil, key.count == 32,
              PVBridgeRestoreBackup(provider.rawValue, root.path, id, archive.path, key, recoveryKey, &error),
              error == nil else { throw PingVelaError("BACKUP_RESTORE_FAILED") }
        return key
    }
}

public enum VoiceCodec {
    public static func decode(_ ogg: Data) throws -> Data {
        var error: NSError?
        guard let data = PVBridgeDecodeVoice(ogg, &error), error == nil else {
            throw PingVelaError("VOICE_DECODING_FAILED")
        }
        return data
    }

    public static func encode(_ pcm: Data) throws -> Data {
        var error: NSError?
        guard let data = PVBridgeEncodeVoice(pcm, &error), error == nil else {
            throw PingVelaError("VOICE_ENCODING_FAILED")
        }
        return data
    }
}
