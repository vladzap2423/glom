package io.pingvela.sdk;

import io.pingvela.bridge.Bridge;
import java.io.File;
import java.io.IOException;
import java.util.Arrays;
import java.util.UUID;

/** Run off the UI thread. The caller owns the key arrays and should wipe them after use. */
public final class MobileBackup {
    private MobileBackup() {}
    private static IOException failure(String action, Exception e) {
        String code = e.getMessage();
        return new IOException(code != null && code.matches("[A-Z_]{1,32}") ? action + "/" + code : action);
    }

    public static void exportProfile(String provider, File root, UUID slot, File archive,
                                     byte[] profileKey, byte[] recoveryKey) throws IOException {
        try {
            Bridge.exportBackup(provider,root.getAbsolutePath(),slot.toString(),
                    archive.getAbsolutePath(),profileKey,recoveryKey);
        } catch (Exception e) { throw failure("BACKUP_EXPORT_FAILED",e); }
    }

    /** Restore into a new directory and return the key to wrap with KeystoreMasterKey.importKey. */
    public static byte[] restore(String provider, File root, UUID slot, File archive,
                                 byte[] recoveryKey) throws IOException {
        byte[] key = null;
        try {
            key = Bridge.backupProfileKey(provider,slot.toString(),archive.getAbsolutePath(),recoveryKey);
            Bridge.restoreBackup(provider,root.getAbsolutePath(),slot.toString(),
                    archive.getAbsolutePath(),key,recoveryKey);
            return key;
        } catch (Exception e) {
            if (key != null) Arrays.fill(key,(byte)0);
            throw failure("BACKUP_RESTORE_FAILED",e);
        }
    }
}
