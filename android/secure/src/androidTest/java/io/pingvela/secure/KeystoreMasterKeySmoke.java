package io.pingvela.secure;

import android.content.Context;
import java.util.Arrays;
import java.util.UUID;

/** Run from an instrumented Android test with the target application's Context. */
public final class KeystoreMasterKeySmoke {
    private KeystoreMasterKeySmoke() {}
    public static void run(Context context) throws Exception {
        KeystoreMasterKey store = new KeystoreMasterKey(context);
        UUID profile = UUID.randomUUID(), other = UUID.randomUUID();
        try {
            if (store.load(profile) != null) throw new AssertionError("Unexpected existing key");
            byte[] key = store.loadOrCreate(profile);
            if (key.length != 32 || !Arrays.equals(key, store.loadOrCreate(profile)))
                throw new AssertionError("Key mismatch");
            if (Arrays.equals(key, store.loadOrCreate(other))) throw new AssertionError("Keys must differ");
            store.delete(profile);
            if (store.load(profile) != null) throw new AssertionError("Key was not deleted");
            Arrays.fill(key, (byte) 0);
        } finally {
            store.delete(profile);
            store.delete(other);
        }
    }
}
