package io.github.fankes.audioshare;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.EOFException;
import java.io.IOException;
import java.util.Arrays;

public final class ProtocolTest {
    private static final byte[] HEADER = {(byte) 0x80, (byte) 0xBB, 0, 0, 2, 0, 16, 0};

    private ProtocolTest() {}

    public static void main(String[] args) throws IOException {
        fragmentedHeaderPreservesPcm();
        rejectsInvalidHeader();
        rejectsTruncatedHeader();
        fragmentedPcmPreservesCompleteFrames();
        emptyPcmDoesNotWrite();
        rejectsTruncatedFrames();
        propagatesSinkFailure();
        feedbackHasExactLittleEndianLayout();
        feedbackPreservesUnknownValues();
        rawPcmWithFeedbackMagicIsNotFramed();
        progressHasExactLittleEndianLayout();
        System.out.println("ProtocolTest: all 11 test groups passed");
    }

    private static void fragmentedHeaderPreservesPcm() throws IOException {
        byte[] stream = Arrays.copyOf(HEADER, 12);
        stream[8] = 42;
        for (int fragment = 1; fragment <= 8; fragment++) {
            FragmentedInput input = new FragmentedInput(stream, fragment);

            Protocol.readHeader(input);

            assert input.read() == 42 : "Header consumed the first PCM byte";
            assert input.available() == 3 : "Header consumed beyond its 8 bytes";
        }
    }

    private static void rejectsInvalidHeader() throws IOException {
        for (int index = 0; index < HEADER.length; index++) {
            byte[] invalid = HEADER.clone();
            invalid[index] ^= 1;

            try {
                Protocol.readHeader(new FragmentedInput(invalid, 1));
                throw new AssertionError("Accepted invalid header byte " + index);
            } catch (EOFException exception) {
                throw new AssertionError("Invalid full header reported as truncated", exception);
            } catch (IOException expected) {
                assert expected.getMessage().contains("48000 Hz stereo PCM16");
            }
        }
    }

    private static void rejectsTruncatedHeader() throws IOException {
        for (int length = 0; length < HEADER.length; length++) {
            byte[] truncated = Arrays.copyOf(HEADER, length);

            try {
                Protocol.readHeader(new FragmentedInput(truncated, 2));
                throw new AssertionError("Accepted header of length " + length);
            } catch (EOFException expected) {
                assert expected.getMessage().equals("Truncated audio header");
            }
        }
    }

    private static void fragmentedPcmPreservesCompleteFrames() throws IOException {
        byte[] pcm = new byte[20000];
        for (int index = 0; index < pcm.length; index++) {
            pcm[index] = (byte) index;
        }
        for (int fragment : new int[] {1, 2, 3, 4, 7, 8191, 8192, 10000}) {
            ByteArrayOutputStream received = new ByteArrayOutputStream();

            Protocol.pump(new FragmentedInput(pcm, fragment), (buffer, length) -> {
                assert length > 0 && length % 4 == 0 : "Sink received an incomplete frame";
                received.write(buffer, 0, length);
            });

            assert Arrays.equals(received.toByteArray(), pcm)
                    : "Fragmentation changed PCM bytes for fragment size " + fragment;
        }
    }

    private static void emptyPcmDoesNotWrite() throws IOException {
        Protocol.pump(new ByteArrayInputStream(new byte[0]), (buffer, length) -> {
            throw new AssertionError("Empty stream wrote audio");
        });
    }

    private static void rejectsTruncatedFrames() throws IOException {
        for (int trailing = 1; trailing <= 3; trailing++) {
            byte[] pcm = {10, 20, 30, 40, 50, 60, 70};
            ByteArrayOutputStream received = new ByteArrayOutputStream();

            try {
                Protocol.pump(new FragmentedInput(Arrays.copyOf(pcm, 4 + trailing), 1),
                        (buffer, length) -> received.write(buffer, 0, length));
                throw new AssertionError("Accepted partial PCM frame of length " + trailing);
            } catch (EOFException expected) {
                assert expected.getMessage().equals("Truncated PCM frame");
            }

            assert Arrays.equals(received.toByteArray(), new byte[] {10, 20, 30, 40})
                    : "Partial final frame reached the sink";
        }
    }

    private static void propagatesSinkFailure() throws IOException {
        IOException failure = new IOException("Playback failed");

        try {
            Protocol.pump(new ByteArrayInputStream(new byte[8]), (buffer, length) -> {
                throw failure;
            });
            throw new AssertionError("Sink error was swallowed");
        } catch (IOException expected) {
            assert expected == failure : "Sink error was replaced";
        }
    }

    private static void feedbackHasExactLittleEndianLayout() {
        byte[] feedback = Protocol.feedback(0x12345678, 0x0102030405060708L,
                0x1112131415161718L, 0x21222324, 0x31323334, -2, 0x41424344,
                0x5152535455565758L);

        byte[] expected = {
                0x41, 0x53, 0x44, 0x31, 0x78, 0x56, 0x34, 0x12,
                0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01,
                0x18, 0x17, 0x16, 0x15, 0x14, 0x13, 0x12, 0x11,
                0x24, 0x23, 0x22, 0x21, 0x34, 0x33, 0x32, 0x31,
                (byte) 0xfe, (byte) 0xff, (byte) 0xff, (byte) 0xff,
                0x44, 0x43, 0x42, 0x41, 0x58, 0x57, 0x56, 0x55,
                0x54, 0x53, 0x52, 0x51
        };
        assert Arrays.equals(feedback, expected) : "Feedback layout differs from ASD1";
    }

    private static void feedbackPreservesUnknownValues() {
        byte[] feedback = Protocol.feedback(0, 0, 0, -1, -1, -1, 0, 0);

        assert feedback.length == 48;
        for (int index = 4; index < 48; index++) {
            assert feedback[index] == (index >= 24 && index < 36 ? (byte) 0xff : 0)
                    : "Incorrect unknown/default byte at " + index;
        }
    }

    private static void rawPcmWithFeedbackMagicIsNotFramed() throws IOException {
        byte[] pcm = Protocol.feedback(1920, 123456789, 1920, -1, -1, -1, 0, 42);
        byte[] stream = Arrays.copyOf(HEADER, HEADER.length + pcm.length);
        System.arraycopy(pcm, 0, stream, HEADER.length, pcm.length);
        ByteArrayOutputStream received = new ByteArrayOutputStream();
        FragmentedInput input = new FragmentedInput(stream, 3);

        Protocol.readHeader(input);
        Protocol.pump(input, (buffer, length) -> received.write(buffer, 0, length));

        assert Arrays.equals(received.toByteArray(), pcm) : "Raw PCM was treated as packets";
    }

    private static void progressHasExactLittleEndianLayout() {
        byte[] progress = Protocol.progress(0x0102030405060708L);
        byte[] expected = new byte[48];
        byte[] prefix = {0x41, 0x53, 0x50, 0x31, 0, 0, 0, 0,
                0x08, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01};
        System.arraycopy(prefix, 0, expected, 0, prefix.length);

        assert Arrays.equals(progress, expected) : "Progress layout differs from ASP1";
    }

    private static final class FragmentedInput extends ByteArrayInputStream {
        private final int fragment;
        private boolean returnZero = true;

        FragmentedInput(byte[] data, int fragment) {
            super(data);
            this.fragment = fragment;
        }

        @Override
        public synchronized int read(byte[] buffer, int offset, int length) {
            if (returnZero) {
                returnZero = false;
                return 0;
            }
            returnZero = true;
            return super.read(buffer, offset, Math.min(length, fragment));
        }
    }
}
