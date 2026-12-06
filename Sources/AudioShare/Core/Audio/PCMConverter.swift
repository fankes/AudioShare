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
        else { throw SharingError("系统音频格式不可用") }
        let frames = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frames > 0 else { return Data() }
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else {
            throw SharingError("无法创建音频缓冲区")
        }
        input.frameLength = AVAudioFrameCount(frames)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frames), into: input.mutableAudioBufferList,
        )
        guard status == noErr else { throw SharingError("无法读取系统音频（\(status)）") }
        return try self.convert(input)
    }

    func convert(_ input: AVAudioPCMBuffer) throws -> Data {
        guard input.frameLength > 0 else { return Data() }
        guard input.format.sampleRate == AudioProtocol.sampleRate,
              input.format.channelCount == AudioProtocol.channels
        else { throw SharingError("系统未提供 48 kHz 双声道音频") }
        if self.sourceFormat != input.format {
            guard let output = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: AudioProtocol.sampleRate,
                channels: AudioProtocol.channels, interleaved: true,
            ), let converter = AVAudioConverter(from: input.format, to: output) else {
                throw SharingError("无法转换系统音频格式")
            }
            self.sourceFormat = input.format
            self.converter = converter
        }
        guard let converter = self.converter,
              let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: input.frameLength)
        else { throw SharingError("无法创建 PCM 缓冲区") }
        try converter.convert(to: output, from: input)
        let buffer = output.audioBufferList.pointee.mBuffers
        guard let bytes = buffer.mData else { throw SharingError("PCM 音频数据为空") }
        let count = Int(output.frameLength) * AudioProtocol.bytesPerFrame
        guard count <= Int(buffer.mDataByteSize) else { throw SharingError("PCM 音频长度无效") }
        return Data(bytes: bytes, count: count)
    }
}
