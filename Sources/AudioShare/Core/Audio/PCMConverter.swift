import AVFAudio
import CoreMedia
import Foundation

final class PCMConverter {
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?

    func convert(_ sampleBuffer: CMSampleBuffer) throws -> Data {
        guard sampleBuffer.isValid, CMSampleBufferDataIsReady(sampleBuffer),
              let description = sampleBuffer.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd)
        else { throw SharingError(L10n.string("System audio format is unavailable")) }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return Data() }
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw SharingError(L10n.string("Could not create audio buffer"))
        }
        input.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: input.mutableAudioBufferList,
        )
        guard status == noErr else { throw SharingError(L10n.string("Could not read system audio (\(status))")) }
        return try self.convert(input)
    }

    func convert(_ input: AVAudioPCMBuffer) throws -> Data {
        guard input.frameLength > 0 else { return Data() }
        guard input.format.sampleRate == AudioProtocol.sampleRate,
              input.format.channelCount == AudioProtocol.channels
        else { throw SharingError(L10n.string("The system did not provide 48 kHz stereo audio")) }
        if self.sourceFormat != input.format {
            guard let output = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: AudioProtocol.sampleRate,
                channels: AudioProtocol.channels, interleaved: true,
            ), let converter = AVAudioConverter(from: input.format, to: output) else {
                throw SharingError(L10n.string("Could not convert system audio format"))
            }
            self.sourceFormat = input.format
            self.converter = converter
        }
        guard let converter = self.converter,
              let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: input.frameLength)
        else { throw SharingError(L10n.string("Could not create PCM buffer")) }
        try converter.convert(to: output, from: input)
        let buffer = output.audioBufferList.pointee.mBuffers
        guard let bytes = buffer.mData else { throw SharingError(L10n.string("PCM audio data is empty")) }
        let count = Int(output.frameLength) * AudioProtocol.bytesPerFrame
        guard count <= Int(buffer.mDataByteSize) else { throw SharingError(L10n.string("PCM audio length is invalid")) }
        return Data(bytes: bytes, count: count)
    }
}
