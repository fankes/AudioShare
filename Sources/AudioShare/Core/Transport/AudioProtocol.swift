import Foundation

enum AudioProtocol {
    static let sampleRate = 48000.0
    static let channels: UInt32 = 2
    static let bytesPerFrame = 4
    static let header = Data([0x80, 0xBB, 0, 0, 2, 0, 16, 0])
    static let ready = Data("READY\n".utf8)
    static let maximumPendingBytes = 48000
    static let maximumUnwrittenFrames: UInt64 = 48000
}
