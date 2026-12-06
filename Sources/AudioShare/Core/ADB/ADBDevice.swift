import Foundation

struct ADBDevice: Identifiable, Sendable, Equatable {
    enum State: Sendable, Equatable {
        case device
        case unauthorized
        case offline
        case other(String)
    }

    let serial: String
    let name: String
    let state: State

    var id: String {
        self.serial
    }

    var isAvailable: Bool {
        self.state == .device
    }

    var statusTitle: String {
        switch self.state {
        case .device: "已连接"
        case .unauthorized: "未授权，请在设备上允许 USB 调试"
        case .offline: "离线"
        case .other: "不可用"
        }
    }

    static func parse(_ output: String) -> [ADBDevice] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard fields.count >= 2,
                  fields[0] != "List", !fields[0].hasPrefix("*"),
                  !fields[0].hasPrefix("adb:"),
                  fields[0] != "error:" else { return nil }
            let state: State = switch fields[1] {
            case "device": .device
            case "unauthorized": .unauthorized
            case "offline": .offline
            default: .other(fields[1])
            }
            let model = fields.dropFirst(2).first(where: { $0.hasPrefix("model:") })
                .map { String($0.dropFirst("model:".count)).replacingOccurrences(of: "_", with: " ") }
            return ADBDevice(
                serial: fields[0],
                name: model.flatMap { $0.isEmpty ? nil : $0 } ?? fields[0],
                state: state,
            )
        }
    }
}
