package io.github.fankes.audioshare;

public final class PlaybackPositionTest {
    private PlaybackPositionTest() {}

    public static void main(String[] args) {
        headExtendsUnsignedWraps();
        timestampAlignsWithHeadEpoch();
        pendingIncludesOutputPipeline();
        invalidTimestampsAreUnknown();
        System.out.println("PlaybackPositionTest: all 4 test groups passed");
    }

    private static void headExtendsUnsignedWraps() {
        PlaybackPosition position = new PlaybackPosition();

        assert position.extendHead(0) == 0;
        assert position.extendHead(Integer.MAX_VALUE) == 2147483647L;
        assert position.extendHead(Integer.MIN_VALUE) == 2147483648L;
        assert position.extendHead(-1) == 4294967295L;
        assert position.extendHead(3) == 4294967299L;
        assert position.extendHead(-1) == 8589934591L;
        assert position.extendHead(0) == 8589934592L;
    }

    private static void timestampAlignsWithHeadEpoch() {
        assert PlaybackPosition.extendTimestamp(0xfffffff0L, 0x100000010L) == 0xfffffff0L;
        assert PlaybackPosition.extendTimestamp(0x10, 0xfffffff0L) == 0x100000010L;
        assert PlaybackPosition.extendTimestamp(0x80000010L, 0x180000020L) == 0x180000010L;
        assert PlaybackPosition.extendTimestamp(0x200000030L, 0x200000040L) == 0x200000030L;
    }

    private static void pendingIncludesOutputPipeline() {
        long start = 1_000_000_000L;
        long now = 3_000_000_000L;

        assert PlaybackPosition.outputPendingMilliseconds(48000, 38400,
                now, now, start, true) == 200;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 38400,
                now - 100_000_000L, now, start, true) == 100;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 38400,
                now + 100_000_000L, now, start, true) == 300;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 48000,
                now - 100_000_000L, now, start, true) == 0;
    }

    private static void invalidTimestampsAreUnknown() {
        long start = 1_000_000_000L;
        long now = 4_000_000_000L;

        assert PlaybackPosition.outputPendingMilliseconds(48000, 38400,
                now, now, start, false) == -1;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 38400,
                now, now, 0, true) == -1;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 48001,
                now, now, start, true) == -1;
        assert PlaybackPosition.outputPendingMilliseconds(48000, -1,
                now, now, start, true) == -1;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 0,
                start - 1, now, start, true) == -1;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 0,
                now - 2_000_000_001L, now, start, true) == -1;
        assert PlaybackPosition.outputPendingMilliseconds(48000, 0,
                now + 1_000_000_001L, now, start, true) == -1;
    }
}
