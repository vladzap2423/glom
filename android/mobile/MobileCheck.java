package io.pingvela.check;

import android.app.Instrumentation;
import android.app.Activity;
import android.os.Bundle;
import io.pingvela.sdk.*;
import io.pingvela.secure.*;
import java.util.*;
import java.io.File;
import java.security.SecureRandom;

public final class MobileCheck extends Instrumentation {
    private boolean qr;
    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        qr = "1".equals(args.getString("qr"));
        start();
    }
    @Override public void onStart() {
        Bundle result = new Bundle();
        List<GoBridgeTransport> live = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        int status = Activity.RESULT_CANCELED;
        try {
            byte[] opus = io.pingvela.bridge.Bridge.encodeVoice(new byte[96000]);
            byte[] wave = io.pingvela.bridge.Bridge.decodeVoice(opus);
            if (wave.length != 96044 || opus[0] != 'O' || wave[0] != 'R')
                throw new AssertionError("Voice codec failed");
            android.graphics.Bitmap image = android.graphics.Bitmap.createBitmap(8,8,android.graphics.Bitmap.Config.ARGB_8888);
            java.io.ByteArrayOutputStream output = new java.io.ByteArrayOutputStream();
            if (!image.compress(android.graphics.Bitmap.CompressFormat.JPEG, 85, output))
                throw new AssertionError("JPEG encode failed");
            image.recycle();
            byte[] photo = output.toByteArray();
            PingVela offline = new PingVela((path,input) -> {
                boolean voice = "voice".equals(input.get("kind"));
                if (!path.endsWith("upload") || !"test-chat".equals(input.get("key")) ||
                        !Arrays.equals(voice ? opus : photo, Base64.getDecoder().decode((String)input.get("base64"))) ||
                        (voice && !Integer.valueOf(1).equals(input.get("duration"))))
                    throw new AssertionError("Unexpected upload");
                return Collections.singletonMap("note","ok");
            }).account(UUID.randomUUID());
            offline.uploadBytes("test-chat","photo.jpg",photo,null,null,"photo",null);
            offline.uploadBytes("test-chat","voice.ogg",opus,null,null,"voice",1);
            KeystoreMasterKeySmoke.run(getTargetContext());
            KeystoreMasterKey keys = new KeystoreMasterKey(getTargetContext());
            for(String provider: new String[]{"MAX","MAX","WhatsApp","WhatsApp"}) {
                UUID slot = UUID.randomUUID();
                byte[] key = keys.loadOrCreate(slot);
                GoBridgeTransport transport;
                try { transport = GoBridgeTransport.open(provider,getTargetContext().getFilesDir(),slot,key); }
                finally { Arrays.fill(key,(byte)0); }
                transport.close();
                File home = getTargetContext().getFilesDir();
                File backup = new File(home,slot + ".pvb");
                File restored = new File(home,"restored");
                byte[] recovery = new byte[32];
                new SecureRandom().nextBytes(recovery);
                key = keys.load(slot);
                try { MobileBackup.exportProfile(provider,home,slot,backup,key,recovery); }
                finally { Arrays.fill(key,(byte)0); }
                byte[] imported = MobileBackup.restore(provider,restored,slot,backup,recovery);
                Arrays.fill(recovery,(byte)0);
                try {
                    keys.delete(slot);
                    keys.importKey(slot,imported);
                    try (GoBridgeTransport reader = GoBridgeTransport.open(provider,restored,slot,imported)) {
                        if (!new PingVela(reader).account(slot).chats().isEmpty())
                            throw new AssertionError("Unexpected archive data");
                    }
                    try {
                        keys.importKey(slot,new byte[32]);
                        throw new AssertionError("Overwritten key");
                    } catch (java.security.GeneralSecurityException expected) {}
                } finally { Arrays.fill(imported,(byte)0); }
                try (GoBridgeTransport wrong = GoBridgeTransport.open(provider,
                        getTargetContext().getFilesDir(),slot,new byte[32])) {
                    throw new AssertionError("Wrong key accepted");
                } catch (java.io.IOException expected) {
                    // Reopen with the original key to rule out a stale profile lock.
                }
                key = keys.load(slot);
                try { transport = GoBridgeTransport.open(provider,getTargetContext().getFilesDir(),slot,key); }
                finally { Arrays.fill(key,(byte)0); }
                live.add(transport);
                PingVela api = new PingVela(transport).account(slot);
                if (!api.chats().isEmpty() || !provider.equals(api.status().get(0).source))
                    throw new AssertionError("Wrong profile");
                PingVela.ChangeBatch initial = api.changeBatch("", 0);
                PingVela.ChangeBatch idle = api.changeBatch(initial.cursor, 0);
                if (!initial.changed || !initial.reset || !initial.events.isEmpty() ||
                        idle.changed || idle.reset || !idle.events.isEmpty())
                    throw new AssertionError("Wrong local change cursor");
                String absent = Json.encode(Arrays.asList(provider, slot.toString(), "fixture"));
                if (!api.chatsByKeys(Collections.singletonList(absent)).isEmpty())
                    throw new AssertionError("Unexpected local chat");
                Models.AuthState form = api.auth(slot, PingVela.AuthOp.BEGIN, Collections.singletonMap("method","phone"));
                if (!"phone".equals(form.step) || form.qr != null || form.pairingCode != null)
                    throw new AssertionError("Expected offline phone entry");
                if (qr && seen.add(provider)) {
                    Models.AuthState state = api.auth(slot,PingVela.AuthOp.BEGIN,Collections.emptyMap());
                    for (int i=0;i<90 && state.qr==null && state.error==null;i++){
                        Thread.sleep(500);
                        state=api.auth(slot,PingVela.AuthOp.POLL,Collections.emptyMap());
                    }
                    if(state.qr==null || !state.qr.startsWith("data:image/png;base64,"))
                        throw new AssertionError("QR unavailable for "+provider);
                }
            }
            result.putString("result",qr?"PINGVELA_QR_PASS":"PINGVELA_MOBILE_PASS");
            status = Activity.RESULT_OK;
        } catch(Throwable error) {
            result.putString("result",error.getClass().getName()+": "+error.getMessage());
        } finally {
            for(GoBridgeTransport client:live) try {client.close();}catch(Exception e){status=Activity.RESULT_CANCELED;}
        }
        finish(status,result);
    }
}
