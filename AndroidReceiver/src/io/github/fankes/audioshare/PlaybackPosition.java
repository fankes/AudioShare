package io.github.fankes.audioshare;

final class PlaybackPosition {
    private long previousHead;
    private long headEpoch;

    long extendHead(int head) {
        long unsignedHead = head & 0xffffffffL;
        if (unsignedHead < previousHead) {
            headEpoch += 1L << 32;
        }
        previousHead = unsignedHead;
        return headEpoch + unsignedHead;
    }

    static long extendTimestamp(long position, long extendedHead) {
        long extended = (extendedHead & ~0xffffffffL) | (position & 0xffffffffL);
        if (extended - extendedHead > (1L << 31)) {
            extended -= 1L << 32;
        } else if (extendedHead - extended > (1L << 31)) {
            extended += 1L << 32;
        }
        return extended;
    }

    static int outputPendingMilliseconds(long writtenFrames, long timestampFrames,
            long timestampNanos, long nowNanos, long playingStartNanos, boolean playing) {
        if (!playing || playingStartNanos == 0 || timestampFrames < 0
                || timestampFrames > writtenFrames || timestampNanos < playingStartNanos
                || timestampNanos - nowNanos > 1_000_000_000L
                || nowNanos - timestampNanos > 2_000_000_000L) {
            return -1;
        }
        long pendingFrames = writtenFrames - timestampFrames
                - (nowNanos - timestampNanos) * Protocol.SAMPLE_RATE / 1_000_000_000L;
        return (int) Math.min(Integer.MAX_VALUE,
                Math.max(0, pendingFrames) * 1000 / Protocol.SAMPLE_RATE);
    }
}
