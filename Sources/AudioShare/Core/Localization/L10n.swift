import Foundation

enum L10n {
    /// SwiftPM's executable accessor searches beside the app, not inside Contents/Resources.
    static let bundle = Bundle.main.url(forResource: "AudioShare_AudioShare", withExtension: "bundle")
        .flatMap(Bundle.init(url:)) ?? Bundle.module

    static func string(_ value: String.LocalizationValue) -> String {
        String(localized: value, bundle: self.bundle)
    }
}
