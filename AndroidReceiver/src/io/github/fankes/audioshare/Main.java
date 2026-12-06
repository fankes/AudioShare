package io.github.fankes.audioshare;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.Build;
import android.os.Process;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

public final class Main {
    private Main() {}

    public static void main(String[] args) {
        try {
            run(args);
            System.exit(0);
        } catch (Exception exception) {
            System.err.println("AudioShare receiver: " + exception.getMessage());
            exception.printStackTrace(System.err);
            System.exit(1);
        }
    }

    private static void run(String[] args) throws IOException {
        if (args.length != 2 || args[0].isEmpty() || !args[1].matches("[0-9a-fA-F]{32}")) {
            throw new IllegalArgumentException("Usage: Main <socketName> <32-hex-token>");
        }
        System.out.println("AUDIOSHARE_PID:" + Process.myPid());
        System.out.flush();

        try (LocalSocket socket = new LocalSocket()) {
            socket.connect(new LocalSocketAddress(args[0], LocalSocketAddress.Namespace.ABSTRACT));
            InputStream input = socket.getInputStream();
            OutputStream output = socket.getOutputStream();
            output.write(args[1].getBytes(StandardCharsets.US_ASCII));
            output.flush();
            Protocol.readHeader(input);

            int minimum = AudioTrack.getMinBufferSize(Protocol.SAMPLE_RATE,
                    AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT);
            if (minimum <= 0 || minimum % Protocol.FRAME_BYTES != 0
                    || minimum > Integer.MAX_VALUE / 2) {
                throw new IOException("Invalid minimum AudioTrack buffer size: " + minimum);
            }
            AudioTrack.Builder builder = new AudioTrack.Builder()
                    .setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                            .build())
                    .setAudioFormat(new AudioFormat.Builder()
                            .setSampleRate(Protocol.SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .build())
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(2 * minimum);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY);
            }
            AudioTrack track = builder.build();
            try {
                if (track.getState() != AudioTrack.STATE_INITIALIZED) {
                    throw new IOException("AudioTrack initialization failed");
                }
                output.write("READY\n".getBytes(StandardCharsets.US_ASCII));
                output.flush();
                Protocol.pump(input, new Playback(track, minimum));
            } finally {
                track.release();
            }
        }
    }

    private static final class Playback implements Protocol.FrameSink {
        private final AudioTrack track;
        private int preRollRemaining;

        Playback(AudioTrack track, int minimum) {
            this.track = track;
            preRollRemaining = minimum;
        }

        @Override
        public void writeFrames(byte[] buffer, int length) throws IOException {
            int offset = 0;
            while (offset < length) {
                boolean preRoll = preRollRemaining > 0;
                int requested = preRoll ? Math.min(length - offset, preRollRemaining) : length - offset;
                // A stopped track cannot drain, so never block while filling the pre-roll.
                int written = track.write(buffer, offset, requested,
                        preRoll ? AudioTrack.WRITE_NON_BLOCKING : AudioTrack.WRITE_BLOCKING);
                if (written <= 0 || written > requested || written % Protocol.FRAME_BYTES != 0) {
                    throw new IOException("AudioTrack write failed: " + written);
                }
                offset += written;
                if (preRoll) {
                    preRollRemaining -= written;
                    if (preRollRemaining == 0) {
                        track.play();
                    }
                }
            }
        }
    }
}
