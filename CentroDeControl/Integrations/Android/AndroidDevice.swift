import Foundation

nonisolated struct AndroidDevice: Identifiable, Hashable, Sendable {
    let serial: String
    let state: String
    let model: String
    var id: String { serial }
    var isEmulator: Bool { serial.hasPrefix("emulator-") }
    var label: String { "\(model.replacingOccurrences(of: "_", with: " ")) · \(serial)" + (state == "device" ? "" : " (\(state))") }
}
