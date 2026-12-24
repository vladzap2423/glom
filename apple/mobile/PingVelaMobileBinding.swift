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
