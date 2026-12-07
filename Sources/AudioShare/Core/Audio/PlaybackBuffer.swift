enum PlaybackBuffer {
    static let range = 40 ... 500
    static let step = 10
    static let defaultMilliseconds = 160

    static func normalized(_ milliseconds: Int) -> Int {
        let bounded = min(self.range.upperBound, max(self.range.lowerBound, milliseconds))
        return bounded / self.step * self.step
    }
}
