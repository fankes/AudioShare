package io.github.fankes.audioshare;

import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;

final class Protocol {
    static final int SAMPLE_RATE = 48000;
    static final int FRAME_BYTES = 4;

    interface FrameSink {
        void writeFrames(byte[] buffer, int length) throws IOException;
    }

    private Protocol() {}

    static void readHeader(InputStream input) throws IOException {
        byte[] expected = {(byte) 0x80, (byte) 0xBB, 0, 0, 2, 0, 16, 0};
        byte[] header = new byte[expected.length];
        int offset = 0;
        while (offset < header.length) {
            int count = readSome(input, header, offset, header.length - offset);
            if (count < 0) {
                throw new EOFException("Truncated audio header");
            }
            offset += count;
        }
        for (int index = 0; index < expected.length; index++) {
            if (header[index] != expected[index]) {
                throw new IOException("Expected 48000 Hz stereo PCM16 header");
            }
        }
    }

    static void pump(InputStream input, FrameSink sink) throws IOException {
        byte[] buffer = new byte[8192];
        int remaining = 0;
        while (true) {
            int count = readSome(input, buffer, remaining, buffer.length - remaining);
            if (count < 0) {
                if (remaining != 0) {
                    throw new EOFException("Truncated PCM frame");
                }
                return;
            }
            int available = remaining + count;
            int complete = available - available % FRAME_BYTES;
            if (complete > 0) {
                sink.writeFrames(buffer, complete);
            }
            remaining = available - complete;
            System.arraycopy(buffer, complete, buffer, 0, remaining);
        }
    }

    static byte[] progress(long writtenFrames) {
        return ByteBuffer.allocate(48).order(ByteOrder.LITTLE_ENDIAN)
                .put(new byte[] {'A', 'S', 'P', '1'})
                .putInt(0)
                .putLong(writtenFrames)
                .array();
    }

    // ASD1 diagnostics and ASP1 write acknowledgements share fixed-size reverse records.
    static byte[] feedback(int bufferFrames, long writtenFrames, long trackQueuedFrames,
            int underruns, int performanceMode, int outputPendingMs, int routedDeviceType,
            long writePeakMicroseconds) {
        return ByteBuffer.allocate(48).order(ByteOrder.LITTLE_ENDIAN)
                .put(new byte[] {'A', 'S', 'D', '1'})
                .putInt(bufferFrames)          // 4: UInt32, actual effective size
                .putLong(writtenFrames)       // 8: UInt64, accepted by AudioTrack
                .putLong(trackQueuedFrames)   // 16: UInt64, excludes downstream pipeline
                .putInt(underruns)            // 24: UInt32, -1 means unknown
                .putInt(performanceMode)      // 28: UInt32, -1 means unknown
                .putInt(outputPendingMs)      // 32: Int32, -1 means unknown; overlaps queue
                .putInt(routedDeviceType)     // 36: UInt32, 0 means unknown
                .putLong(writePeakMicroseconds) // 40: UInt64, peak since previous sample
                .array();
    }

    private static int readSome(InputStream input, byte[] buffer, int offset, int length)
            throws IOException {
        int count = input.read(buffer, offset, length);
        if (count == 0) {
            int value = input.read();
            if (value < 0) {
                return -1;
            }
            buffer[offset] = (byte) value;
            return 1;
        }
        return count;
    }
}
