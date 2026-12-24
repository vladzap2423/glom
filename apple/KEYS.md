# Optional Keychain master keys

On iOS and macOS, `KeychainMasterKey` stores a distinct random 32-byte key
for each profile UUID in the device Keychain. The default service is
`io.pingvela.history-key.v1`. Set a stable application-specific service if
needed. With the Data Protection Keychain, the key is available while the device is
unlocked and is bound to this device. On macOS, if the Data Protection
Keychain requires a missing entitlement, the SDK creates the item in the
default Keychain. Its availability then follows that Keychain's lock settings
and access controls.

```swift
let keys = try KeychainMasterKey()
let key = try keys.loadOrCreate(profileID) // new history only
// For existing history, use try keys.load(profileID) and handle nil as a recovery error.
```

Pass the bytes to the encrypted history initializer. Keep them out of logs,
preferences and backups. Keychain access can fail when the device is locked
or its access controls deny the operation. Propagate these errors.
Delete history before calling `delete(profileID)`. Losing the key makes the
history unreadable. No automatic rotation or recovery is provided.

Run `PV_TEST_KEYCHAIN=1 swift test` to opt into the Keychain round trip on a
signed-in test machine. Keychain access may prompt for authorization.

## Isolated simulator smoke test

Run `apple/scripts/keychain-simulator-smoke.sh` from the repository root with
full Xcode and an installed iOS simulator runtime. The script creates a fresh
simulator, compiles an ad hoc signed simulator executable with embedded
Keychain entitlements, and checks two random test profiles. It shuts down and
deletes that simulator on exit. No physical device or macOS login Keychain is
used. The XCTest remains opt-in because SwiftPM test runners may lack the
required Keychain entitlement.
