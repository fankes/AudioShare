@testable import AudioShare
import AVFAudio
import Foundation
import Testing

struct PCMTests {
    @Test func `planar stereo becomes interleaved PCM 16`() throws {
        let format = try #require(AVAudioFormat(
            standardFormatWithSampleRate: 48000, channels: 2,
        ))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3))
        input.frameLength = 3
        let channels = try #require(input.floatChannelData)
        channels[0][0] = 0
        channels[0][1] = 0.5
        channels[0][2] = -0.5
        channels[1][0] = -0.5
        channels[1][1] = 0
        channels[1][2] = 0.5
        let data = try PCMConverter().convert(input)
        #expect(data == Data([0, 0, 0, 192, 0, 64, 0, 0, 0, 192, 0, 64]))
    }

    @Test func `clips outside PCM 16 range`() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
        input.frameLength = 1
        let channels = try #require(input.floatChannelData)
        channels[0][0] = 2
        channels[1][0] = -2
        #expect(try PCMConverter().convert(input) == Data([255, 127, 0, 128]))
    }

    @Test func `empty buffer does not emit audio`() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
        #expect(try PCMConverter().convert(input).isEmpty)
    }

    @Test func `rejects unexpected sample rate`() throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2))
        let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1))
        input.frameLength = 1
        #expect(throws: SharingError.self) { try PCMConverter().convert(input) }
    }

    @Test func `accepts source layout change`() throws {
        let converter = PCMConverter()
        for interleaved in [false, true] {
            let format = try #require(AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2, interleaved: interleaved,
            ))
            let input = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2))
            input.frameLength = 2
            for buffer in UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList) {
                if let bytes = buffer.mData {
                    memset(bytes, 0, Int(buffer.mDataByteSize))
                }
            }
            #expect(try converter.convert(input) == Data(repeating: 0, count: 8))
        }
    }
}
