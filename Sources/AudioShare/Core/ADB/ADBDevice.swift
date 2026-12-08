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
        case .device: L10n.string("Connected")
        case .unauthorized: L10n.string("Unauthorized. Allow USB debugging on the device.")
        case .offline: L10n.string("Offline")
        case .other: L10n.string("Unavailable")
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
