import Foundation
import Observation

/// Lightweight power and thermal state monitor used to reduce background CPU, network and GPU
/// drain without altering audio quality or normal playback.
@MainActor
@Observable
final class PowerProfile {
    static let shared = PowerProfile()

    private(set) var isLowPowerModeEnabled: Bool
    private(set) var thermalState: ProcessInfo.ThermalState

    nonisolated(unsafe) private var powerObserver: NSObjectProtocol?
    nonisolated(unsafe) private var thermalObserver: NSObjectProtocol?

    init(
        isLowPowerModeEnabled: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState,
        observeSystem: Bool = true
    ) {
        self.isLowPowerModeEnabled = isLowPowerModeEnabled
        self.thermalState = thermalState
        if observeSystem {
            let center = NotificationCenter.default
            powerObserver = center.addObserver(
                forName: .NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isLowPowerModeEnabled = ProcessInfo.processInfo.isLowPowerModeEnabled
                }
            }
            thermalObserver = center.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.thermalState = ProcessInfo.processInfo.thermalState
                }
            }
        }
    }

    deinit {
        if let powerObserver { NotificationCenter.default.removeObserver(powerObserver) }
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
    }

    /// True when iOS Low Power Mode is on or the device is under serious/critical thermal load.
    var shouldConserveBattery: Bool {
        Self.shouldConserveBattery(lowPower: isLowPowerModeEnabled, thermal: thermalState)
    }

    /// Whether speculative video/Canvas warming for neighbouring tracks should run right now.
    func allowsSpeculativeVideoWarming(isInForeground: Bool, isCellularOrConstrained: Bool) -> Bool {
        Self.allowsSpeculativeVideoWarming(
            isInForeground: isInForeground,
            lowPower: isLowPowerModeEnabled,
            thermal: thermalState,
            isCellularOrConstrained: isCellularOrConstrained
        )
    }

    /// Delay used to coalesce bursts of widget timeline reloads.
    var widgetReloadDebounce: Duration {
        shouldConserveBattery ? .seconds(3.0) : .milliseconds(1500)
    }

    static func shouldConserveBattery(lowPower: Bool, thermal: ProcessInfo.ThermalState) -> Bool {
        lowPower || thermal == .serious || thermal == .critical
    }

    static func allowsSpeculativeVideoWarming(
        isInForeground: Bool,
        lowPower: Bool,
        thermal: ProcessInfo.ThermalState,
        isCellularOrConstrained: Bool
    ) -> Bool {
        isInForeground && !lowPower && thermal != .serious && thermal != .critical && !isCellularOrConstrained
    }

    /// Updates state deterministically in unit tests without mutating global `ProcessInfo`.
    func setForTesting(lowPower: Bool, thermal: ProcessInfo.ThermalState) {
        isLowPowerModeEnabled = lowPower
        thermalState = thermal
    }
}
