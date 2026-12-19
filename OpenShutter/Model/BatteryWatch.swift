import Foundation
import UIKit
import CameraCore

/// Watches the battery while the camera is on screen, so a recording or a long exposure doesn't end on a dead phone
/// without a word. The model turns it on when the camera starts and off when the app leaves the front or the gallery
/// covers the camera; UIKit only sends battery readings while monitoring is on, and nothing else in the app reads them.
@MainActor
final class BatteryWatch {
    /// Called with the level the battery just fell to: 20 or 10.
    var onWarning: ((Int) -> Void)?

    private var warning = BatteryWarning()
    private var observers: [NSObjectProtocol] = []

    /// Starting again after a stop: the first reading only sets where the level starts, and a gallery visit doesn't
    /// bring back a warning already given.
    func start() {
        guard observers.isEmpty else { return }
        warning.restart()
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        // Plugging in counts as well as the level: no warning while the phone charges.
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check() }
            })
        }
        check()
    }

    func stop() {
        guard !observers.isEmpty else { return }
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        UIDevice.current.isBatteryMonitoringEnabled = false
    }

    private func check() {
        let device = UIDevice.current
        let charging = device.batteryState == .charging || device.batteryState == .full
        if let level = warning.update(level: Double(device.batteryLevel), isCharging: charging) {
            onWarning?(level)
        }
    }
}
