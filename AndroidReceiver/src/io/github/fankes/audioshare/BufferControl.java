package io.github.fankes.audioshare;

import java.util.concurrent.atomic.AtomicReference;

final class BufferControl {
    private final AtomicReference<Request> pending = new AtomicReference<>();

    static final class Request {
        final int sequence;
        final int milliseconds;

        Request(int sequence, int milliseconds) {
            this.sequence = sequence;
            this.milliseconds = milliseconds;
        }
    }

    boolean offer(String line) {
        if (line.length() > 128) {
            return false;
        }
        String[] fields = line.split(" ", -1);
        if (fields.length != 3 || !fields[0].equals("BUFFER") || !fields[1].matches("[0-9]+")) {
            return false;
        }
        try {
            int sequence = Integer.parseInt(fields[1]);
            int milliseconds = PlaybackConfiguration.parseMilliseconds(fields[2]);
            if (sequence <= 0) {
                return false;
            }
            pending.set(new Request(sequence, milliseconds));
            return true;
        } catch (IllegalArgumentException exception) {
            return false;
        }
    }

    Request take() {
        return pending.getAndSet(null);
    }
}
