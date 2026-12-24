package io.pingvela.lab;

import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;

import java.io.IOException;
import java.util.Arrays;

final class VoiceCapture {
    static final int RATE = 48_000;
    private static final int MAX_BYTES = RATE * 2 * 90;
    volatile boolean stopped;
    volatile boolean cancelled;

    byte[] record() throws IOException {
        int minimum = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT);
        if (minimum <= 0) throw new IOException("Audio unavailable");
        AudioRecord input = new AudioRecord(MediaRecorder.AudioSource.MIC, RATE,
                AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, Math.max(minimum, 8192));
        byte[] pcm = new byte[MAX_BYTES];
        short[] frames = new short[960];
        int length = 0;
        try {
            if (cancelled) return new byte[0];
            if (input.getState() != AudioRecord.STATE_INITIALIZED) throw new IOException("Audio unavailable");
            input.startRecording();
            if (input.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) {
                throw new IOException("Recording unavailable");
            }
            long deadline = android.os.SystemClock.elapsedRealtime() + 90_000;
            while (!stopped && length < pcm.length && android.os.SystemClock.elapsedRealtime() < deadline) {
                int count = input.read(frames, 0, Math.min(frames.length, (pcm.length - length) / 2),
                        AudioRecord.READ_NON_BLOCKING);
                if (count < 0) throw new IOException("Audio read failed");
                if (count == 0) android.os.SystemClock.sleep(10);
                for (int i = 0; i < count; i++) {
                    pcm[length++] = (byte) frames[i];
                    pcm[length++] = (byte) (frames[i] >>> 8);
                }
            }
            if (cancelled) return new byte[0];
            if (length < RATE / 2) throw new IOException("Recording too short");
            return Arrays.copyOf(pcm, length);
        } finally {
            try {
                if (input.getRecordingState() == AudioRecord.RECORDSTATE_RECORDING) input.stop();
            } finally {
                input.release();
                Arrays.fill(pcm, (byte) 0);
                Arrays.fill(frames, (short) 0);
            }
        }
    }

    void cancel() {
        cancelled = true;
        stopped = true;
    }
}
