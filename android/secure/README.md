# Optional Android Keystore master keys

Add `android/secure/src/main/java` to the Android application's Java source
sets. This helper requires Android API 23 or newer and is kept separate from the
plain JVM SDK build. It uses Android Keystore AES-GCM to wrap a random 32-byte
key per profile UUID. Wrapped keys are stored in the application's no-backup
files directory. Hardware backing depends on the device.

```kotlin
val keys = io.pingvela.secure.KeystoreMasterKey(context)
val key = keys.loadOrCreate(profileId) // new history only
try {
    // Open encrypted history with key.
} finally {
    key.fill(0)
}
```

For existing history use `load` and treat null or a decryption error as a
recovery failure. A device reset, app uninstall or invalidated Keystore key can
make history unreadable. Delete history before `delete(profileId)`. There is no
automatic key rotation or recovery. Perform key operations off the UI thread.

The dependency-free `src/androidTest` smoke helper can be invoked from an
instrumented test with the target application's Context. Run it on a device or
emulator with a working Android Keystore.
