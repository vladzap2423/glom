package io.pingvela.secure;

import android.content.Context;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.AtomicFile;
import java.io.DataInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.UUID;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/** API 23+. Wraps a per-profile random history key with an Android Keystore AES key. */
public final class KeystoreMasterKey {
    private static final Object PROCESS_LOCK = new Object();
    private final File directory;
    private final String namespace;

    public KeystoreMasterKey(Context context) {
        Context app = context.getApplicationContext();
        directory = new File(app.getNoBackupFilesDir(), "pingvela-history-keys-v1");
        namespace = app.getPackageName() + ".pingvela.history-key.v1.";
    }

    private interface Operation<T> {
        T run(AtomicFile file, String alias) throws IOException, GeneralSecurityException;
    }

    private <T> T locked(UUID profile, Operation<T> operation)
            throws IOException, GeneralSecurityException {
        if (profile == null || profile.equals(new UUID(0, 0))) throw new IllegalArgumentException("Invalid profile");
        if (!directory.isDirectory() && !directory.mkdirs() && !directory.isDirectory())
            throw new IOException("Cannot create key directory");
        synchronized (PROCESS_LOCK) {
            try (RandomAccessFile lock = new RandomAccessFile(new File(directory, "keys.lock"), "rw");
                 FileLock held = lock.getChannel().lock()) {
                return operation.run(new AtomicFile(new File(directory, profile + ".wrapped")), namespace + profile);
            }
        }
    }

    private static KeyStore keystore() throws GeneralSecurityException, IOException {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        return store;
    }

    private static byte[] read(AtomicFile file, String alias)
            throws IOException, GeneralSecurityException {
        byte[] iv = new byte[12], ciphertext = new byte[48];
        try (DataInputStream in = new DataInputStream(file.openRead())) {
            if (in.readUnsignedByte() != 1) throw new IOException("Invalid wrapped key");
            in.readFully(iv);
            in.readFully(ciphertext);
            if (in.read() != -1) throw new IOException("Invalid wrapped key");
        } catch (FileNotFoundException missing) {
            // AtomicFile may recover a backup during openRead. Missing storage is reported to caller.
            throw missing;
        }
        KeyStore store = keystore();
        java.security.Key key = store.getKey(alias, null);
        if (!(key instanceof SecretKey)) throw new GeneralSecurityException("Wrapping key unavailable");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, (SecretKey) key, new GCMParameterSpec(128, iv));
        cipher.updateAAD(alias.getBytes(StandardCharsets.UTF_8));
        byte[] result = cipher.doFinal(ciphertext);
        if (result.length != 32) {
            Arrays.fill(result, (byte) 0);
            throw new GeneralSecurityException("Invalid history key");
        }
        return result;
    }

    /** Returns null only when no wrapped key exists. Decryption failures propagate. */
    public byte[] load(UUID profile) throws IOException, GeneralSecurityException {
        return locked(profile, (file, alias) -> {
            try { return read(file, alias); }
            catch (FileNotFoundException missing) {
                if (file.getBaseFile().exists() || new File(file.getBaseFile() + ".bak").exists()) throw missing;
                return null;
            }
        });
    }

    public byte[] loadOrCreate(UUID profile) throws IOException, GeneralSecurityException {
        return getOrImport(profile, null);
    }

    /** Wrap a recovered key without replacing a different key already registered for this UUID. */
    public void importKey(UUID profile, byte[] recovered) throws IOException, GeneralSecurityException {
        if (recovered == null || recovered.length != 32) throw new IllegalArgumentException("Invalid recovered key");
        Arrays.fill(getOrImport(profile, recovered), (byte) 0);
    }

    private byte[] getOrImport(UUID profile, byte[] recovered) throws IOException, GeneralSecurityException {
        return locked(profile, (file, alias) -> {
            try {
                byte[] current = read(file, alias);
                if (recovered != null && !java.security.MessageDigest.isEqual(current, recovered)) {
                    Arrays.fill(current, (byte) 0);
                    throw new GeneralSecurityException("Profile key already exists");
                }
                return current;
            } catch (FileNotFoundException missing) {
                if (file.getBaseFile().exists() || new File(file.getBaseFile() + ".bak").exists()) throw missing;
            }
            KeyStore store = keystore();
            SecretKey wrapping;
            if (store.containsAlias(alias)) {
                java.security.Key existing = store.getKey(alias, null);
                if (!(existing instanceof SecretKey)) throw new GeneralSecurityException("Invalid wrapping key");
                wrapping = (SecretKey) existing;
            } else {
                KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
                generator.init(new KeyGenParameterSpec.Builder(alias,
                        KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                        .setKeySize(256).build());
                wrapping = generator.generateKey();
            }
            byte[] key = recovered == null ? new byte[32] : recovered.clone();
            if (recovered == null) new SecureRandom().nextBytes(key);
            try {
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.ENCRYPT_MODE, wrapping);
                cipher.updateAAD(alias.getBytes(StandardCharsets.UTF_8));
                byte[] encrypted = cipher.doFinal(key), iv = cipher.getIV();
                if (iv.length != 12 || encrypted.length != 48) throw new GeneralSecurityException("Invalid GCM output");
                FileOutputStream out = file.startWrite();
                try {
                    out.write(1); out.write(iv); out.write(encrypted);
                    out.getFD().sync();
                    file.finishWrite(out);
                } catch (IOException | RuntimeException error) {
                    file.failWrite(out);
                    throw error;
                }
                byte[] saved = read(file, alias);
                boolean matches = java.security.MessageDigest.isEqual(key, saved);
                Arrays.fill(saved, (byte) 0);
                if (!matches) throw new GeneralSecurityException("History key verification failed");
                return key;
            } catch (IOException | GeneralSecurityException | RuntimeException error) {
                Arrays.fill(key, (byte) 0);
                throw error;
            }
        });
    }

    /** Permanently removes the key. Delete the corresponding encrypted history first. */
    public void delete(UUID profile) throws IOException, GeneralSecurityException {
        locked(profile, (file, alias) -> {
            file.delete();
            if (file.getBaseFile().exists()) throw new IOException("Cannot delete wrapped key");
            KeyStore store = keystore();
            if (store.containsAlias(alias)) store.deleteEntry(alias);
            return null;
        });
    }
}
