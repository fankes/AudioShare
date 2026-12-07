@testable import AudioShare
import Foundation
import Testing

@MainActor
struct PlaybackBufferControlTests {
    @Test func `control matches sequence and accepts fragmented confirmation`() async throws {
        let process = try RunningProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", """
            IFS= read -r line
            [ "$line" = 'BUFFER 2 90' ] || exit 1
            printf 'AUDIOSHARE_BUFFER:1:ok:1920\nAUDIOSHARE_BUFFER:2:ok:'
            sleep 0.05
            printf '4320\n'
            """], acceptsInput: true,
        )
        let frames = try await PlaybackBufferControl.apply(to: process, sequence: 2, milliseconds: 95)
        #expect(frames == 4320)
        #expect(try await process.wait().status == 0)
    }

    @Test func `unsupported buffer control is not reported as success`() async throws {
        let process = try RunningProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "IFS= read -r line; printf 'AUDIOSHARE_BUFFER:1:unsupported:7680\\n'"],
            acceptsInput: true,
        )
        #expect(try await PlaybackBufferControl.apply(to: process, sequence: 1, milliseconds: nil) == nil)
        _ = try await process.wait()
    }

    @Test func `failed buffer control throws without stopping process`() async throws {
        let process = try RunningProcess(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: [
                "-c",
                "IFS= read -r line; printf 'AUDIOSHARE_BUFFER:1:failed:7680\\n'; sleep 0.1; printf alive",
            ],
            acceptsInput: true,
        )
        await #expect(throws: SharingError.self) {
            try await PlaybackBufferControl.apply(to: process, sequence: 1, milliseconds: 80)
        }
        let result = try await process.wait()
        #expect(result.stdout.hasSuffix("alive"))
    }
}
