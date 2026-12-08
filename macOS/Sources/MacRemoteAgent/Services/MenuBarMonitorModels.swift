import Foundation
import SwiftUI

public enum MenuBarMetricKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case cpu
    case gpu
    case temperature
    case ram
    case battery
    case disk
    case network

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .cpu: return "CPU Usage"
        case .gpu: return "GPU Usage"
        case .temperature: return "CPU / GPU Temp"
        case .ram: return "RAM Memory"
        case .battery: return "Battery"
        case .disk: return "Disk Storage"
        case .network: return "Network Speed"
        }
    }

    public var shortLabel: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .temperature: return "Temp"
        case .ram: return "RAM"
        case .battery: return "Bat"
        case .disk: return "Disk"
        case .network: return "Net"
        }
    }

    public var symbolName: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "cube.transparent"
        case .temperature: return "thermometer.medium"
        case .ram: return "memorychip"
        case .battery: return "battery.75"
        case .disk: return "internaldrive"
        case .network: return "arrow.up.arrow.down"
        }
    }
}

public struct MenuBarMetricItemConfig: Codable, Identifiable, Equatable, Sendable {
    public let kind: MenuBarMetricKind
    public var isEnabled: Bool

    public var id: String { kind.rawValue }

    public init(kind: MenuBarMetricKind, isEnabled: Bool = true) {
        self.kind = kind
        self.isEnabled = isEnabled
    }
}

public struct MenuBarMonitorPreferences: Codable, Equatable, Sendable {
    public static let defaultStorageKey = "OneMac.MenuBarMonitorPreferences"

    public var isMonitorEnabled: Bool
    public var showMetricLabels: Bool
    public var refreshIntervalSeconds: Double
    public var items: [MenuBarMetricItemConfig]

    public static let defaultPreferences = MenuBarMonitorPreferences(
        isMonitorEnabled: true,
        showMetricLabels: false,
        refreshIntervalSeconds: 2.0,
        items: MenuBarMetricKind.allCases.map { MenuBarMetricItemConfig(kind: $0, isEnabled: true) }
    )

    public init(
        isMonitorEnabled: Bool = true,
        showMetricLabels: Bool = false,
        refreshIntervalSeconds: Double = 2.0,
        items: [MenuBarMetricItemConfig] = MenuBarMetricKind.allCases.map { MenuBarMetricItemConfig(kind: $0, isEnabled: true) }
    ) {
        self.isMonitorEnabled = isMonitorEnabled
        self.showMetricLabels = showMetricLabels
        self.refreshIntervalSeconds = Self.clampedInterval(refreshIntervalSeconds)
        self.items = Self.normalizedItems(items)
    }

    public var enabledMetrics: [MenuBarMetricKind] {
        items.filter(\.isEnabled).map(\.kind)
    }

    public static func load(from defaults: UserDefaults = .standard, key: String = defaultStorageKey) -> MenuBarMonitorPreferences {
        guard let data = defaults.data(forKey: key),
              var decoded = try? JSONDecoder().decode(MenuBarMonitorPreferences.self, from: data) else {
            return defaultPreferences
        }
        decoded.refreshIntervalSeconds = clampedInterval(decoded.refreshIntervalSeconds)
        decoded.items = normalizedItems(decoded.items)
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard, key: String = defaultStorageKey) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: key)
    }

    public mutating func setEnabled(_ kind: MenuBarMetricKind, enabled: Bool) {
        guard let idx = items.firstIndex(where: { $0.kind == kind }) else { return }
        items[idx].isEnabled = enabled
    }

    public mutating func moveMetrics(fromOffsets source: IndexSet, toOffset destination: Int) {
        items.move(fromOffsets: source, toOffset: destination)
    }

    public mutating func moveMetric(_ kind: MenuBarMetricKind, delta: Int) {
        guard let idx = items.firstIndex(where: { $0.kind == kind }) else { return }
        let target = idx + delta
        guard target >= 0 && target < items.count && target != idx else { return }
        let item = items.remove(at: idx)
        items.insert(item, at: target)
    }

    public mutating func resetDefaults() {
        self = Self.defaultPreferences
    }

    public func samplingOptions(includeAllForDetail: Bool) -> HardwareSamplingOptions {
        if includeAllForDetail {
            return .all
        }
        let enabled = Set(enabledMetrics)
        return HardwareSamplingOptions(
            cpu: enabled.contains(.cpu),
            gpu: enabled.contains(.gpu),
            thermals: enabled.contains(.temperature),
            ram: enabled.contains(.ram),
            battery: enabled.contains(.battery),
            disk: enabled.contains(.disk),
            network: enabled.contains(.network)
        )
    }

    private static func clampedInterval(_ value: Double) -> Double {
        if value <= 1.25 { return 1.0 }
        if value >= 4.0 { return 5.0 }
        return 2.0
    }

    private static func normalizedItems(_ raw: [MenuBarMetricItemConfig]) -> [MenuBarMetricItemConfig] {
        var seen = Set<MenuBarMetricKind>()
        var result: [MenuBarMetricItemConfig] = []
        for entry in raw {
            if seen.insert(entry.kind).inserted {
                result.append(entry)
            }
        }
        for kind in MenuBarMetricKind.allCases where !seen.contains(kind) {
            result.append(MenuBarMetricItemConfig(kind: kind, isEnabled: true))
        }
        return result
    }
}

public struct MenuBarSegment: Equatable, Sendable {
    public let kind: MenuBarMetricKind
    public let symbolName: String
    public let text: String
    public let isSupported: Bool

    public init(kind: MenuBarMetricKind, symbolName: String, text: String, isSupported: Bool) {
        self.kind = kind
        self.symbolName = symbolName
        self.text = text
        self.isSupported = isSupported
    }
}

public enum MenuBarMetricFormatter {
    public static func segments(
        for preferences: MenuBarMonitorPreferences,
        snapshot: HardwareSnapshot?
    ) -> [MenuBarSegment] {
        preferences.enabledMetrics.map { segment(for: $0, snapshot: snapshot, showLabel: preferences.showMetricLabels) }
    }

    public static func segment(
        for kind: MenuBarMetricKind,
        snapshot: HardwareSnapshot?,
        showLabel: Bool
    ) -> MenuBarSegment {
        guard let snap = snapshot else {
            let placeholder = showLabel ? "\(kind.shortLabel) …" : "…"
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: placeholder, isSupported: true)
        }

        switch kind {
        case .cpu:
            guard snap.cpu.isSupported else {
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "CPU N/A" : "N/A", isSupported: false)
            }
            let val = "\(Int(snap.cpu.usagePercent.rounded()))%"
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "CPU \(val)" : val, isSupported: true)

        case .gpu:
            guard snap.gpu.isSupported, let gpuPct = snap.gpu.usagePercent else {
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "GPU N/A" : "N/A", isSupported: false)
            }
            let val = "\(Int(gpuPct.rounded()))%"
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "GPU \(val)" : val, isSupported: true)

        case .temperature:
            let cpuT = snap.thermals.cpuCelsius
            let gpuT = snap.thermals.gpuCelsius
            if cpuT == nil && gpuT == nil {
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "Temp N/A" : "N/A", isSupported: false)
            }
            if showLabel {
                if let c = cpuT, let g = gpuT {
                    return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: "C \(Int(c.rounded()))° G \(Int(g.rounded()))°", isSupported: true)
                } else if let c = cpuT {
                    return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: "CPU \(Int(c.rounded()))°", isSupported: true)
                } else if let g = gpuT {
                    return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: "GPU \(Int(g.rounded()))°", isSupported: true)
                }
            }
            let primary = cpuT ?? gpuT ?? 0
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: "\(Int(primary.rounded()))°", isSupported: true)

        case .ram:
            guard snap.ram.isSupported else {
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "RAM N/A" : "N/A", isSupported: false)
            }
            let pctText = "\(Int(snap.ram.usagePercent.rounded()))%"
            if showLabel {
                let freeText = compactGiB(snap.ram.freeBytes)
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: "RAM \(pctText) (\(freeText))", isSupported: true)
            }
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: pctText, isSupported: true)

        case .battery:
            guard snap.battery.isPresent, let pct = snap.battery.chargePercent else {
                return MenuBarSegment(kind: kind, symbolName: "battery.0", text: showLabel ? "Bat N/A" : "N/A", isSupported: false)
            }
            let icon: String
            if snap.battery.isCharging {
                icon = "battery.100.bolt"
            } else if pct >= 75 {
                icon = "battery.75"
            } else if pct >= 40 {
                icon = "battery.50"
            } else {
                icon = "battery.25"
            }
            let suffix = snap.battery.isCharging ? "⚡" : ""
            let text = showLabel ? "Bat \(pct)%\(suffix)" : "\(pct)%\(suffix)"
            return MenuBarSegment(kind: kind, symbolName: icon, text: text, isSupported: true)

        case .disk:
            guard snap.storage.isSupported else {
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "Disk N/A" : "N/A", isSupported: false)
            }
            let val = "\(Int(snap.storage.usagePercent.rounded()))%"
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "Disk \(val)" : val, isSupported: true)

        case .network:
            guard snap.network.isSupported else {
                return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "Net N/A" : "N/A", isSupported: false)
            }
            let down = compactRate(snap.network.downloadBytesPerSec)
            let up = compactRate(snap.network.uploadBytesPerSec)
            let val = "↓\(down) ↑\(up)"
            return MenuBarSegment(kind: kind, symbolName: kind.symbolName, text: showLabel ? "Net \(val)" : val, isSupported: true)
        }
    }

    public static func liveValueSummary(for kind: MenuBarMetricKind, snapshot: HardwareSnapshot?) -> (text: String, isSupported: Bool) {
        guard let snap = snapshot else { return ("Sampling…", true) }
        switch kind {
        case .cpu:
            guard snap.cpu.isSupported else { return ("Unsupported", false) }
            return (String(format: "%.1f%% (%d cores)", snap.cpu.usagePercent, snap.cpu.totalCores), true)
        case .gpu:
            guard snap.gpu.isSupported, let pct = snap.gpu.usagePercent else { return ("Unsupported", false) }
            return (String(format: "%.0f%% (%@)", pct, snap.gpu.modelName ?? "GPU"), true)
        case .temperature:
            guard snap.thermals.cpuCelsius != nil || snap.thermals.gpuCelsius != nil else {
                return ("Unsupported", false)
            }
            var parts: [String] = []
            if let c = snap.thermals.cpuCelsius { parts.append(String(format: "CPU %.1f°C", c)) }
            if let g = snap.thermals.gpuCelsius { parts.append(String(format: "GPU %.1f°C", g)) }
            return (parts.joined(separator: " • "), true)
        case .ram:
            guard snap.ram.isSupported else { return ("Unsupported", false) }
            let avail = ByteCountFormatter.string(fromByteCount: Int64(min(snap.ram.freeBytes, UInt64(Int64.max))), countStyle: .memory)
            return (String(format: "%.1f%% (%@ free)", snap.ram.usagePercent, avail), true)
        case .battery:
            guard snap.battery.isPresent, let pct = snap.battery.chargePercent else {
                return ("Unsupported (No Battery)", false)
            }
            let status = snap.battery.isCharging ? "Charging" : (snap.battery.isExternalPowerConnected ? "Plugged In" : "On Battery")
            return ("\(pct)% • \(status)", true)
        case .disk:
            guard snap.storage.isSupported else { return ("Unsupported", false) }
            let avail = ByteCountFormatter.string(fromByteCount: snap.storage.availableBytes, countStyle: .file)
            return (String(format: "%.1f%% (%@ avail)", snap.storage.usagePercent, avail), true)
        case .network:
            guard snap.network.isSupported else { return ("Unsupported", false) }
            let down = compactRatePerSec(snap.network.downloadBytesPerSec)
            let up = compactRatePerSec(snap.network.uploadBytesPerSec)
            return ("↓ \(down)  ↑ \(up)", true)
        }
    }

    public static func compactRate(_ bytesPerSec: Double) -> String {
        let clamped = max(0, bytesPerSec)
        if clamped < 1_024 {
            return "\(Int(clamped))B"
        } else if clamped < 1_048_576 {
            let kb = clamped / 1_024.0
            return kb >= 100 ? "\(Int(kb.rounded()))K" : String(format: "%.0fK", kb)
        } else if clamped < 1_073_741_824 {
            let mb = clamped / 1_048_576.0
            return String(format: "%.1fM", mb)
        } else {
            let gb = clamped / 1_073_741_824.0
            return String(format: "%.1fG", gb)
        }
    }

    public static func compactRatePerSec(_ bytesPerSec: Double) -> String {
        "\(compactRate(bytesPerSec))/s"
    }

    public static func compactGiB(_ bytes: UInt64) -> String {
        let gib = Double(bytes) / 1_073_741_824.0
        return String(format: "%.1fG", gib)
    }
}
