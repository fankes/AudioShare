package io.github.fankes.audioshare;

import android.media.AudioAttributes;
import android.media.AudioDeviceInfo;
import android.media.AudioFormat;
import android.media.AudioTimestamp;
import android.media.AudioTrack;
import android.net.LocalSocket;
import android.net.LocalSocketAddress;
import android.os.Build;
import android.os.Process;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.atomic.AtomicLong;

public final class Main {
    private Main() {}

    public static void main(String[] args) {
        try {
            run(args);
            System.exit(0);
        } catch (Exception exception) {
            System.err.println("AudioShare receiver failed; see local stderr for details");
            exception.printStackTrace(System.err);
            System.exit(1);
        }
    }

    private static void run(String[] args) throws IOException {
        PlaybackConfiguration configuration = PlaybackConfiguration.fromArguments(args);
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
            int capacityBytes = configuration.capacityBytes(minimum);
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
                    .setBufferSizeInBytes(capacityBytes);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                builder.setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY);
            }
            AudioTrack track = builder.build();
            Thread telemetry = null;
            try {
                if (track.getState() != AudioTrack.STATE_INITIALIZED) {
                    throw new IOException("AudioTrack initialization failed");
                }
                int systemDefaultFrames = PlaybackConfiguration.defaultFrames(minimum);
                int systemDefaultThreshold = -1;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    requireBufferSize(track.setBufferSizeInFrames(systemDefaultFrames));
                    systemDefaultFrames = track.getBufferSizeInFrames();
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        track.setStartThresholdInFrames(systemDefaultFrames);
                        systemDefaultThreshold = track.getStartThresholdInFrames();
                    }
                }
                int sizeResult = -1;
                int thresholdResult = systemDefaultThreshold;
                int preRollBytes = minimum;
                if (configuration.bufferMilliseconds != 0) {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                        sizeResult = track.setBufferSizeInFrames(configuration.requestedFrames());
                        requireBufferSize(sizeResult);
                    }
                    int effectiveFrames = track.getBufferSizeInFrames();
                    requireBufferSize(effectiveFrames);
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        thresholdResult = track.setStartThresholdInFrames(effectiveFrames);
                    }
                    preRollBytes = effectiveFrames * Protocol.FRAME_BYTES;
                }
                System.err.println("AudioShare playback buffer: requestedFrames="
                        + configuration.requestedFrames() + ", allocatedFrames="
                        + capacityBytes / Protocol.FRAME_BYTES + ", effectiveFrames="
                        + track.getBufferSizeInFrames() + ", sizeResult=" + sizeResult
                        + ", thresholdResult=" + thresholdResult
                        + ", defaultFrames=" + systemDefaultFrames
                        + ", capacityFrames=" + (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N
                        ? track.getBufferCapacityInFrames() : track.getBufferSizeInFrames()));
                Playback playback = new Playback(track, preRollBytes, output);
                output.write("READY\n".getBytes(StandardCharsets.US_ASCII));
                output.flush();
                telemetry = new Thread(() -> sendTelemetry(track, playback, output),
                        "AudioShare telemetry");
                telemetry.setDaemon(true);
                telemetry.start();
                Protocol.pump(input, playback);
            } finally {
                // Closing before joining also releases a telemetry write blocked by a silent peer.
                try {
                    socket.close();
                } finally {
                    stopDaemon(telemetry);
                    track.release();
                }
            }
        }
    }

    private static void requireBufferSize(int frames) throws IOException {
        if (frames <= 0 || frames > Integer.MAX_VALUE / Protocol.FRAME_BYTES) {
            throw new IOException("Invalid effective AudioTrack buffer size: " + frames);
        }
    }

    private static void stopDaemon(Thread thread) {
        if (thread != null) {
            thread.interrupt();
            try {
                thread.join(250);
            } catch (InterruptedException exception) {
                Thread.currentThread().interrupt();
            }
        }
    }

    private static void sendTelemetry(AudioTrack track, Playback playback, OutputStream output) {
        PlaybackPosition position = new PlaybackPosition();
        AudioTimestamp timestamp = new AudioTimestamp();
        boolean timestampAvailable = false;
        long lastSampleNanos = 0;
        int underruns = -1;
        int performanceMode = -1;
        int routeType = 0;
        int bufferFrames = track.getBufferSizeInFrames();
        try {
            while (!Thread.currentThread().isInterrupted()) {
                long head = position.extendHead(track.getPlaybackHeadPosition());
                long nowNanos = System.nanoTime();
                if (nowNanos - lastSampleNanos >= 1_000_000_000L) {
                    lastSampleNanos = nowNanos;
                    timestampAvailable = track.getTimestamp(timestamp);
                    underruns = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N
                            ? track.getUnderrunCount() : -1;
                    performanceMode = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                            ? track.getPerformanceMode() : -1;
                    AudioDeviceInfo routedDevice = track.getRoutedDevice();
                    routeType = routedDevice == null ? 0 : routedDevice.getType();
                    bufferFrames = track.getBufferSizeInFrames();
                }
                long writtenFrames = playback.writtenFrames;
                int pendingMs = timestampAvailable
                        ? PlaybackPosition.outputPendingMilliseconds(writtenFrames,
                                PlaybackPosition.extendTimestamp(timestamp.framePosition, head),
                                timestamp.nanoTime, nowNanos, playback.playingStartNanos,
                                track.getPlayState() == AudioTrack.PLAYSTATE_PLAYING) : -1;
                byte[] feedback = Protocol.feedback(bufferFrames, writtenFrames,
                        Math.max(0, writtenFrames - head), underruns, performanceMode, pendingMs,
                        routeType,
                        playback.writePeakNanos.getAndSet(0) / 1000);
                synchronized (output) {
                    output.write(feedback);
                    output.flush();
                }
                Thread.sleep(100);
            }
        } catch (InterruptedException exception) {
            Thread.currentThread().interrupt();
        } catch (Exception exception) {
            System.err.println("AudioShare telemetry stopped; playback remains independent");
            exception.printStackTrace(System.err);
        }
    }

    private static final class Playback implements Protocol.FrameSink {
        private final AudioTrack track;
        private final OutputStream output;
        private final AtomicLong writePeakNanos = new AtomicLong();
        private volatile long writtenFrames;
        private volatile long playingStartNanos;
        private int preRollRemaining;

        Playback(AudioTrack track, int preRollBytes, OutputStream output) {
            this.track = track;
            this.output = output;
            preRollRemaining = preRollBytes;
        }

        @Override
        public void writeFrames(byte[] buffer, int length) throws IOException {
            int offset = 0;
            while (offset < length) {
                boolean preRoll = preRollRemaining > 0;
                int requested = preRoll ? Math.min(length - offset, preRollRemaining) : length - offset;
                // A stopped track cannot drain, so never block while filling the pre-roll.
                long startNanos = preRoll ? 0 : System.nanoTime();
                int written = track.write(buffer, offset, requested,
                        preRoll ? AudioTrack.WRITE_NON_BLOCKING : AudioTrack.WRITE_BLOCKING);
                if (!preRoll) {
                    long elapsedNanos = System.nanoTime() - startNanos;
                    // AtomicLong.accumulateAndGet is unavailable on Android 23.
                    long peak;
                    do {
                        peak = writePeakNanos.get();
                    } while (elapsedNanos > peak && !writePeakNanos.compareAndSet(peak, elapsedNanos));
                }
                if (written <= 0 || written > requested || written % Protocol.FRAME_BYTES != 0) {
                    throw new IOException("AudioTrack write failed: " + written);
                }
                writtenFrames += written / Protocol.FRAME_BYTES;
                synchronized (output) {
                    output.write(Protocol.progress(writtenFrames));
                    output.flush();
                }
                offset += written;
                if (preRoll) {
                    preRollRemaining -= written;
                    if (preRollRemaining == 0) {
                        playingStartNanos = System.nanoTime();
                        track.play();
                    }
                }
            }
        }
    }
}
