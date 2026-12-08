@testable import AudioShare
import Foundation
import Testing

struct LocalizationTests {
    @Test func `both languages contain the same complete translations and format arguments`() throws {
        let english = try self.translations("en")
        let chinese = try self.translations("zh-Hans")
        #expect(Set(english.keys) == Set(chinese.keys))
        #expect(english.values.allSatisfy { !$0.isEmpty })
        #expect(chinese.values.allSatisfy { !$0.isEmpty })
        let pattern = #/%(?:\d+\$)?[@d]/#
        for key in english.keys {
            let source = key.matches(of: pattern).map { String($0.output) }
            let translated = try #require(chinese[key]).matches(of: pattern).map { String($0.output) }
            #expect(source == translated, "Format arguments differ for: \(key)")
        }
    }

    @Test(arguments: ["en", "zh-Hans"])
    func `localized UI text and interpolated errors use the requested resource bundle`(language: String) throws {
        let path = try #require(L10n.bundle.path(forResource: language.lowercased(), ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        #expect(String(localized: "Devices", bundle: bundle) == (language == "en" ? "Devices" : "设备"))
        #expect(String(localized: "Changes take effect the next time you share.", bundle: bundle) ==
            (language == "en" ? "Changes take effect the next time you share." : "调整将在下一次共享时生效。"))
        let status: Int32 = 7
        let detail = "test diagnostic"
        #expect(String(localized: "Process exited (status \(status)): \(detail)", bundle: bundle) ==
            (language == "en" ? "Process exited (status 7): test diagnostic" : "进程退出（状态 7）：test diagnostic"))
        #expect(String(localized: "Could not read system audio (\(status))", bundle: bundle) ==
            (language == "en" ? "Could not read system audio (7)" : "无法读取系统音频（7）"))
    }

    @Test func `system language matching uses English as the unsupported language fallback`() {
        let available = ["en", "zh-Hans"]
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["en-US"]) == ["en"])
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["zh-CN"]) == ["zh-Hans"])
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["zh-Hans-SG"]) == ["zh-Hans"])
        #expect(Bundle.preferredLocalizations(from: available, forPreferences: ["fr-FR"]) == ["en"])
    }

    private func translations(_ language: String) throws -> [String: String] {
        let path = try #require(L10n.bundle.path(forResource: language.lowercased(), ofType: "lproj"))
        let data = try Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("Localizable.strings"))
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }
}
