package io.pingvela.secure;

import android.app.Instrumentation;
import android.app.Activity;
import android.os.Bundle;
import io.pingvela.storage.EncryptedHistory;
import java.io.File;
import java.util.UUID;

/** Standalone instrumented check for Android Keystore and JNI storage. */
public final class DeviceTest extends Instrumentation {
    @Override public void onCreate(Bundle args) { super.onCreate(args); start(); }
    @Override public void onStart() {
        Bundle result = new Bundle();
        try {
            KeystoreMasterKeySmoke.run(getTargetContext());
            KeystoreMasterKey keys = new KeystoreMasterKey(getTargetContext());
            UUID profile = UUID.randomUUID();
            File file = new File(getTargetContext().getFilesDir(),profile+".db");
            try {
                try (EncryptedHistory db = new EncryptedHistory(file.getPath(),"slot",keys.loadOrCreate(profile))) {
                    String saved = db.call("{\"op\":\"put\",\"chat\":\"one\",\"messages\":[{\"id\":\"a\",\"t\":1,\"author\":\"Я\",\"body\":\"Проверка\"}]}");
                    if (!saved.contains("\"written\":1")) throw new AssertionError(saved);
                }
                try (EncryptedHistory db = new EncryptedHistory(file.getPath(),"slot",keys.load(profile))) {
                    if (!db.call("{\"op\":\"search\",\"query\":\"проверка\"}").contains("Проверка"))
                        throw new AssertionError("Search after reopen failed");
                }
            } finally { file.delete(); keys.delete(profile); }
            result.putString("result","PINGVELA_DEVICE_PASS");
            finish(Activity.RESULT_OK,result);
        } catch (Throwable error) {
            result.putString("result",error.getClass().getName()+": "+error.getMessage());
            finish(Activity.RESULT_CANCELED,result);
        }
    }
}
