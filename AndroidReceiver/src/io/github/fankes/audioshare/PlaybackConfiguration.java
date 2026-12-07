package io.github.fankes.audioshare;

final class PlaybackConfiguration {
    final int bufferMilliseconds;

    private PlaybackConfiguration(int bufferMilliseconds) {
        this.bufferMilliseconds = bufferMilliseconds;
    }

    static PlaybackConfiguration fromArguments(String[] args) {
        if ((args.length != 2 && args.length != 3) || args[0].isEmpty()
                || !args[1].matches("[0-9a-fA-F]{32}")) {
            throw new IllegalArgumentException(
                    "Usage: Main <socketName> <32-hex-token> [bufferMilliseconds]");
        }
        return new PlaybackConfiguration(args.length == 3 ? parseMilliseconds(args[2]) : 0);
    }

    static int parseMilliseconds(String value) {
        if (!value.matches("[0-9]+")) {
            throw new IllegalArgumentException("Invalid playback buffer milliseconds");
        }
        int milliseconds;
        try {
            milliseconds = Integer.parseInt(value);
        } catch (NumberFormatException exception) {
            throw new IllegalArgumentException("Invalid playback buffer milliseconds");
        }
        if (milliseconds != 0
                && (milliseconds < 40 || milliseconds > 500 || milliseconds % 10 != 0)) {
            throw new IllegalArgumentException("Playback buffer must be 0 or 40..500 in 10 ms steps");
        }
        return milliseconds;
    }

    static int framesForMilliseconds(int milliseconds) {
        return milliseconds * (Protocol.SAMPLE_RATE / 1000);
    }

    int requestedFrames() {
        return framesForMilliseconds(bufferMilliseconds);
    }

    int capacityBytes(int minimumBytes, boolean liveBufferSupported) {
        defaultFrames(minimumBytes);
        if (liveBufferSupported) {
            return Math.max(2 * minimumBytes, framesForMilliseconds(500) * Protocol.FRAME_BYTES);
        }
        return bufferMilliseconds == 0 ? 2 * minimumBytes
                : Math.max(minimumBytes, requestedFrames() * Protocol.FRAME_BYTES);
    }

    static int defaultFrames(int minimumBytes) {
        if (minimumBytes <= 0 || minimumBytes % Protocol.FRAME_BYTES != 0
                || minimumBytes > Integer.MAX_VALUE / 2) {
            throw new IllegalArgumentException("Invalid minimum AudioTrack buffer size: " + minimumBytes);
        }
        return 2 * minimumBytes / Protocol.FRAME_BYTES;
    }
}
