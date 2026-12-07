package io.github.fankes.audioshare;

public final class BufferControlTest {
    private BufferControlTest() {}

    public static void main(String[] args) {
        acceptsValidBoundaries();
        rejectsMalformedCommands();
        newestRequestWins();
        invalidCommandPreservesPendingRequest();
        System.out.println("BufferControlTest: all 4 test groups passed");
    }

    private static void acceptsValidBoundaries() {
        BufferControl control = new BufferControl();

        assert control.offer("BUFFER 1 0");
        BufferControl.Request automatic = control.take();
        assert automatic.sequence == 1 && automatic.milliseconds == 0;
        assert control.offer("BUFFER 2147483647 500");
        BufferControl.Request maximum = control.take();
        assert maximum.sequence == 2147483647 && maximum.milliseconds == 500;
        for (int milliseconds = 40; milliseconds <= 500; milliseconds += 10) {
            assert control.offer("BUFFER 2 " + milliseconds);
            assert control.take().milliseconds == milliseconds;
        }
    }

    private static void rejectsMalformedCommands() {
        BufferControl control = new BufferControl();
        for (String line : new String[] {"", "BUFFER", "BUFFER 1", "BUFFER 1 40 extra",
                "buffer 1 40", "BUFFER  1 40", "BUFFER 1 40 ", " BUFFER 1 40", "BUFFER\t1\t40",
                "BUFFER 0 40", "BUFFER -1 40", "BUFFER +1 40", "BUFFER 2147483648 40",
                "BUFFER x 40", "BUFFER 1 -1", "BUFFER 1 +40", "BUFFER 1 30", "BUFFER 1 41",
                "BUFFER 1 499", "BUFFER 1 510", "BUFFER 1 40.0", "BUFFER 1 2147483648"}) {
            assert !control.offer(line) : "Accepted malformed command: " + line;
            assert control.take() == null : "Malformed command changed pending request";
        }
        char[] longSequence = new char[120];
        for (int index = 0; index < longSequence.length; index++) {
            longSequence[index] = '0';
        }
        assert !control.offer("BUFFER " + new String(longSequence) + "1 40");
    }

    private static void newestRequestWins() {
        BufferControl control = new BufferControl();

        assert control.take() == null;
        assert control.offer("BUFFER 1 40");
        assert control.offer("BUFFER 2 500");
        assert control.offer("BUFFER 3 0");
        BufferControl.Request latest = control.take();

        assert latest.sequence == 3 && latest.milliseconds == 0;
        assert control.take() == null : "Request was applied twice";
        assert control.offer("BUFFER 4 80");
        assert control.take().sequence == 4;
    }

    private static void invalidCommandPreservesPendingRequest() {
        BufferControl control = new BufferControl();

        assert control.offer("BUFFER 5 90");
        assert !control.offer("BUFFER 6 91");
        BufferControl.Request request = control.take();

        assert request.sequence == 5 && request.milliseconds == 90;
    }
}
