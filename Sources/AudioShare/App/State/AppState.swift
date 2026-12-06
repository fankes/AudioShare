import Foundation
import Observation

@MainActor
@Observable
final class AppState {
    enum Page: String, CaseIterable, Identifiable {
        case devices
        case settings

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .devices: "设备"
            case .settings: "设置"
            }
        }
    }

    enum Appearance: String, CaseIterable, Identifiable {
        case system
        case light
        case dark

        var id: Self {
            self
        }

        var title: String {
            switch self {
            case .system: "跟随系统"
            case .light: "浅色"
            case .dark: "深色"
            }
        }
    }

    var page = Page.devices
    var appearance: Appearance {
        didSet {
            UserDefaults.standard.set(self.appearance.rawValue, forKey: "appearance")
        }
    }

    init() {
        self.appearance = UserDefaults.standard.string(forKey: "appearance")
            .flatMap(Appearance.init(rawValue:)) ?? .system
    }
}
