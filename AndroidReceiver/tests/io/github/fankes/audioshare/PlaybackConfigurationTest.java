package io.github.fankes.audioshare;

public final class PlaybackConfigurationTest {
    private static final String TOKEN = "0123456789abcdef" + "ABCDEF0123456789";

    private PlaybackConfigurationTest() {}

    public static void main(String[] args) {
        defaultPreservesOriginalBuffering();
        manualBufferUsesFramesAndRespectsMinimum();
        rejectsInvalidOptions();
        rejectsInvalidArguments();
        rejectsInvalidMinimum();
        System.out.println("PlaybackConfigurationTest: all 5 test groups passed");
    }

    private static void defaultPreservesOriginalBuffering() {
        for (String[] args : new String[][] {{"receiver", TOKEN}, {"receiver", TOKEN, "0"}}) {
            PlaybackConfiguration configuration = PlaybackConfiguration.fromArguments(args);

            assert configuration.bufferMilliseconds == 0;
            assert configuration.requestedFrames() == 0;
            assert configuration.capacityBytes(4096) == 8192;
            assert configuration.preRollBytes(4096) == 4096;
        }
    }

    private static void manualBufferUsesFramesAndRespectsMinimum() {
        PlaybackConfiguration minimum = PlaybackConfiguration.fromArguments(
                new String[] {"receiver", TOKEN, "40"});
        PlaybackConfiguration middle = PlaybackConfiguration.fromArguments(
                new String[] {"receiver", TOKEN, "130"});
        PlaybackConfiguration maximum = PlaybackConfiguration.fromArguments(
                new String[] {"receiver", TOKEN, "500"});

        assert minimum.requestedFrames() == 1920;
        assert minimum.capacityBytes(4096) == 8192;
        assert minimum.capacityBytes(16384) == 32768;
        assert minimum.preRollBytes(4096) == 7680;
        assert minimum.preRollBytes(16384) == 7680;
        assert middle.requestedFrames() == 6240;
        assert middle.capacityBytes(4096) == 24960;
        assert middle.preRollBytes(4096) == 24960;
        assert maximum.requestedFrames() == 24000;
        assert maximum.capacityBytes(4096) == 96000;
        assert maximum.preRollBytes(4096) == 96000;
        for (int milliseconds = 40; milliseconds <= 500; milliseconds += 10) {
            PlaybackConfiguration.fromArguments(new String[] {"receiver", TOKEN,
                    Integer.toString(milliseconds)});
        }
    }

    private static void rejectsInvalidOptions() {
        for (String option : new String[] {"", "-1", "+40", " 40", "40 ", "1", "30", "39",
                "41", "499", "501", "510", "40.0", "abc", "2147483648", "999999999999999"}) {
            assertRejected(new String[] {"receiver", TOKEN, option});
        }
    }

    private static void rejectsInvalidArguments() {
        for (String[] args : new String[][] {{}, {"receiver"}, {"receiver", TOKEN, "40", "extra"},
                {"", TOKEN}, {"receiver", ""}, {"receiver", TOKEN + "0"},
                {"receiver", TOKEN.substring(1)}, {"receiver", "g123456789abcdefABCDEF0123456789ab"}}) {
            assertRejected(args);
        }
    }

    private static void rejectsInvalidMinimum() {
        PlaybackConfiguration configuration = PlaybackConfiguration.fromArguments(
                new String[] {"receiver", TOKEN});
        for (int minimum : new int[] {-4, 0, 1, 4097, 1073741824, Integer.MAX_VALUE}) {
            try {
                configuration.capacityBytes(minimum);
                throw new AssertionError("Accepted invalid minimum " + minimum);
            } catch (IllegalArgumentException expected) {
                assert expected.getMessage().startsWith("Invalid minimum AudioTrack buffer size");
            }
        }
        assert configuration.capacityBytes(1073741820) == 2147483640;
    }

    private static void assertRejected(String[] args) {
        try {
            PlaybackConfiguration.fromArguments(args);
            throw new AssertionError("Accepted invalid receiver arguments");
        } catch (IllegalArgumentException expected) {
            assert expected.getMessage() != null;
        }
    }
}
