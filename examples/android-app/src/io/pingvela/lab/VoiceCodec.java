package io.pingvela.lab;

import io.pingvela.bridge.Bridge;
import java.io.IOException;

final class VoiceCodec {
    private VoiceCodec() {}
    static byte[] encode(byte[] pcmLittleEndian) throws IOException {
        try {
            return Bridge.encodeVoice(pcmLittleEndian);
        } catch (Exception e) {
            throw new IOException("VOICE_ENCODING_FAILED");
        }
    }
}
