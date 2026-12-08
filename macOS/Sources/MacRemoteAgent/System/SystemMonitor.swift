import Foundation
import IOKit.ps
import CoreAudio
import AudioToolbox
import Darwin

public final class SystemMonitor: @unchecked Sendable {
    private var previousCpuInfo: processor_info_array_t?
    private var previousCpuInfoCount: mach_msg_type_number_t = 0
    private let lock = NSLock()

    public init() {}

    deinit {
        if let prev = previousCpuInfo {
            let size = vm_size_t(MemoryLayout<integer_t>.stride * Int(previousCpuInfoCount))
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev), size)
        }
    }

    public func collectStats() -> SystemStats {
        let cpu = readCpuUsagePercent()
        let ram = readRamUsage()
        let disk = readDiskUsage()
        let battery = readBatteryInfo()
        let audio = SystemController.getVolumeAndMute()
        let brightness = SystemController.getBrightness()
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let uptime = ProcessInfo.processInfo.systemUptime

        return SystemStats(
            cpuUsagePercent: cpu,
            ramUsedBytes: ram.used,
            ramTotalBytes: ram.total,
            diskUsedBytes: disk.used,
            diskTotalBytes: disk.total,
            batteryPercent: battery.percent,
            isCharging: battery.isCharging,
            volumePercent: audio.volume,
            isMuted: audio.isMuted,
            brightnessPercent: brightness,
            hostName: hostName,
            uptimeSeconds: uptime
        )
    }

    private func readCpuUsagePercent() -> Double {
        lock.lock()
        defer { lock.unlock() }

        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let err = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCpuInfo
        )
        guard err == KERN_SUCCESS, let cpuInfo else { return 0 }

        var totalInUse: Int32 = 0
        var totalTicks: Int32 = 0

        for i in 0..<Int(numCPUs) {
            let base = Int(CPU_STATE_MAX) * i
            let user = cpuInfo[base + Int(CPU_STATE_USER)]
            let system = cpuInfo[base + Int(CPU_STATE_SYSTEM)]
            let nice = cpuInfo[base + Int(CPU_STATE_NICE)]
            let idle = cpuInfo[base + Int(CPU_STATE_IDLE)]

            if let prev = previousCpuInfo {
                let dUser = user - prev[base + Int(CPU_STATE_USER)]
                let dSys = system - prev[base + Int(CPU_STATE_SYSTEM)]
                let dNice = nice - prev[base + Int(CPU_STATE_NICE)]
                let dIdle = idle - prev[base + Int(CPU_STATE_IDLE)]
                totalInUse += dUser + dSys + dNice
                totalTicks += dUser + dSys + dNice + dIdle
            } else {
                totalInUse += user + system + nice
                totalTicks += user + system + nice + idle
            }
        }

        if let prev = previousCpuInfo {
            let prevSize = vm_size_t(MemoryLayout<integer_t>.stride * Int(previousCpuInfoCount))
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev), prevSize)
        }
        previousCpuInfo = cpuInfo
        previousCpuInfoCount = numCpuInfo

        guard totalTicks > 0 else { return 0 }
        return (Double(totalInUse) / Double(totalTicks)) * 100.0
    }

    private func readRamUsage() -> (used: UInt64, total: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return (0, total)
        }
        var rawPageSize: vm_size_t = 4096
        host_page_size(mach_host_self(), &rawPageSize)
        let pageSize = UInt64(rawPageSize)
        let active = UInt64(vmStats.active_count) * pageSize
        let wired = UInt64(vmStats.wire_count) * pageSize
        let compressed = UInt64(vmStats.compressor_page_count) * pageSize
        let used = min(total, active + wired + compressed)
        return (used, total)
    }

    private func readDiskUsage() -> (used: UInt64, total: UInt64) {
        guard let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
              let total = (attrs[.systemSize] as? NSNumber)?.uint64Value,
              let free = (attrs[.systemFreeSize] as? NSNumber)?.uint64Value else {
            return (0, 0)
        }
        return (total > free ? total - free : 0, total)
    }

    private func readBatteryInfo() -> (percent: Int?, isCharging: Bool?) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let first = sources.first,
              let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any] else {
            return (nil, nil)
        }
        let current = desc[kIOPSCurrentCapacityKey as String] as? Int
        let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int
        let isCharging = desc[kIOPSIsChargingKey as String] as? Bool
        if let current, let maxCap, maxCap > 0 {
            let pct = Int((Double(current) / Double(maxCap)) * 100.0)
            return (pct, isCharging)
        }
        return (nil, isCharging)
    }
}
