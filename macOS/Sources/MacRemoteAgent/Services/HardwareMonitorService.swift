import Foundation
import IOKit
import IOKit.ps
import Darwin

public final class HardwareMonitorService: @unchecked Sendable {
    private let lock = NSLock()
    private var previousCpuInfo: processor_info_array_t?
    private var previousCpuInfoCount: mach_msg_type_number_t = 0
    private var cachedAppleBatteryHealth: (healthPercent: Double?, condition: String?)?
    private var cachedStorageSample: (metrics: StorageMetrics, uptime: TimeInterval)?
    private var previousNetworkSample: (rxBytes: UInt64, txBytes: UInt64, uptime: TimeInterval)?

    public init() {}

    deinit {
        if let prev = previousCpuInfo {
            let size = vm_size_t(MemoryLayout<integer_t>.stride * Int(previousCpuInfoCount))
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: prev), size)
        }
    }

    public func collectSnapshot(options: HardwareSamplingOptions = .all) -> HardwareSnapshot {
        let cpu = options.cpu
            ? readCpuMetrics()
            : CpuMetrics(
                isSupported: false,
                usagePercent: 0,
                brandName: readSysctlString("machdep.cpu.brand_string") ?? "Mac",
                architecture: "arm64",
                totalCores: ProcessInfo.processInfo.processorCount,
                performanceCores: nil,
                efficiencyCores: nil,
                loadAverage1m: 0,
                uptimeSeconds: ProcessInfo.processInfo.systemUptime
            )
        let gpu = options.gpu ? readGpuMetrics() : GpuMetrics.unsupported
        let ram = options.ram
            ? readRamMetrics()
            : RamMetrics(isSupported: false, totalBytes: ProcessInfo.processInfo.physicalMemory, usedBytes: 0, freeBytes: 0, usagePercent: 0, activeBytes: 0, wiredBytes: 0, compressedBytes: 0)
        let storage = options.disk
            ? readStorageMetrics()
            : StorageMetrics(isSupported: false, totalBytes: 0, usedBytes: 0, availableBytes: 0, usagePercent: 0)
        let thermals = options.thermals
            ? readThermalMetrics()
            : ThermalMetrics(cpuCelsius: nil, gpuCelsius: nil, ssdCelsius: nil, batteryCelsius: nil, thermalStateLabel: currentThermalStateLabel(), sensors: [])
        let battery = options.battery
            ? readBatteryMetrics(fallbackTemp: thermals.batteryCelsius)
            : BatteryMetrics(isPresent: false, chargePercent: nil, isCharging: false, isExternalPowerConnected: false, cycleCount: nil, healthPercent: nil, condition: nil, designCapacityMah: nil, maxCapacityMah: nil, temperatureCelsius: nil)
        let network = options.network ? readNetworkMetrics() : NetworkMetrics.unsupported

        return HardwareSnapshot(
            capturedAt: Date(),
            cpu: cpu,
            gpu: gpu,
            ram: ram,
            storage: storage,
            battery: battery,
            thermals: thermals,
            network: network
        )
    }

    // MARK: - CPU

    private func readCpuMetrics() -> CpuMetrics {
        let usageResult = readCpuUsagePercent()
        let brand = readSysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let totalCores = Int(readSysctlInt("hw.ncpu") ?? ProcessInfo.processInfo.processorCount)
        let perfCores = readSysctlInt("hw.perflevel0.physicalcpu")
        let effCores = readSysctlInt("hw.perflevel1.physicalcpu")

        var arch = "arm64"
        #if arch(x86_64)
        arch = "x86_64"
        #endif

        var loads = [Double](repeating: 0, count: 3)
        _ = getloadavg(&loads, 3)

        return CpuMetrics(
            isSupported: usageResult.isSupported,
            usagePercent: usageResult.percent,
            brandName: brand,
            architecture: arch,
            totalCores: totalCores,
            performanceCores: perfCores,
            efficiencyCores: effCores,
            loadAverage1m: loads[0],
            uptimeSeconds: ProcessInfo.processInfo.systemUptime
        )
    }

    private func readCpuUsagePercent() -> (percent: Double, isSupported: Bool) {
        lock.withLock {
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
            guard err == KERN_SUCCESS, let cpuInfo, numCPUs > 0 else {
                return (0, false)
            }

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
                    totalInUse += max(0, dUser + dSys + dNice)
                    totalTicks += max(0, dUser + dSys + dNice + dIdle)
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

            guard totalTicks > 0 else { return (0, true) }
            return (min(100.0, max(0.0, (Double(totalInUse) / Double(totalTicks)) * 100.0)), true)
        }
    }

    // MARK: - GPU (IOAccelerator PerformanceStatistics)

    private func readGpuMetrics() -> GpuMetrics {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else {
            return .unsupported
        }
        defer { IOObjectRelease(iter) }

        var bestModel: String?
        var bestUsage: Double?
        var bestRenderer: Double?
        var bestTiler: Double?
        var bestInUseMem: UInt64?
        var bestAllocMem: UInt64?

        var svc = IOIteratorNext(iter)
        while svc != 0 {
            defer { IOObjectRelease(svc) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(svc, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = propsRef?.takeRetainedValue() as? [String: Any] {
                let model = (dict["model"] as? String) ?? (dict["IOClass"] as? String)
                if let perf = dict["PerformanceStatistics"] as? [String: Any] {
                    let deviceUtil = numericDouble(perf["Device Utilization %"])
                        ?? numericDouble(perf["GPU Activity(%)"])
                        ?? numericDouble(perf["Renderer Utilization %"])
                    let rendererUtil = numericDouble(perf["Renderer Utilization %"])
                    let tilerUtil = numericDouble(perf["Tiler Utilization %"])
                    let inUse = numericUInt64(perf["In use system memory"])
                        ?? numericUInt64(perf["vramUsedBytes"])
                    let alloc = numericUInt64(perf["Alloc system memory"])
                        ?? numericUInt64(perf["vramFreeBytes"])

                    if bestUsage == nil || (deviceUtil ?? -1) > (bestUsage ?? -1) {
                        bestModel = model ?? bestModel
                        bestUsage = deviceUtil
                        bestRenderer = rendererUtil
                        bestTiler = tilerUtil
                        bestInUseMem = inUse
                        bestAllocMem = alloc
                    }
                } else if bestModel == nil {
                    bestModel = model
                }
            }
            svc = IOIteratorNext(iter)
        }

        guard let usage = bestUsage else {
            return GpuMetrics(
                isSupported: false,
                modelName: bestModel,
                usagePercent: nil,
                rendererUtilizationPercent: bestRenderer,
                tilerUtilizationPercent: bestTiler,
                inUseMemoryBytes: bestInUseMem,
                allocatedMemoryBytes: bestAllocMem
            )
        }

        return GpuMetrics(
            isSupported: true,
            modelName: bestModel,
            usagePercent: min(100.0, max(0.0, usage)),
            rendererUtilizationPercent: bestRenderer.map { min(100.0, max(0.0, $0)) },
            tilerUtilizationPercent: bestTiler.map { min(100.0, max(0.0, $0)) },
            inUseMemoryBytes: bestInUseMem,
            allocatedMemoryBytes: bestAllocMem
        )
    }

    private func numericDouble(_ val: Any?) -> Double? {
        if let num = val as? NSNumber { return num.doubleValue }
        if let dbl = val as? Double { return dbl }
        if let intVal = val as? Int { return Double(intVal) }
        return nil
    }

    private func numericUInt64(_ val: Any?) -> UInt64? {
        if let num = val as? NSNumber {
            let v = num.int64Value
            return v >= 0 ? UInt64(v) : nil
        }
        return nil
    }

    // MARK: - RAM

    private func readRamMetrics() -> RamMetrics {
        let total = ProcessInfo.processInfo.physicalMemory
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return RamMetrics(
                isSupported: false,
                totalBytes: total,
                usedBytes: 0,
                freeBytes: total,
                usagePercent: 0,
                activeBytes: 0,
                wiredBytes: 0,
                compressedBytes: 0
            )
        }

        var rawPageSize: vm_size_t = 4096
        host_page_size(mach_host_self(), &rawPageSize)
        let pageSize = UInt64(rawPageSize)

        let active = UInt64(vmStats.active_count) * pageSize
        let wired = UInt64(vmStats.wire_count) * pageSize
        let compressed = UInt64(vmStats.compressor_page_count) * pageSize
        let used = min(total, active + wired + compressed)
        let free = total > used ? total - used : 0
        let pct = total > 0 ? (Double(used) / Double(total)) * 100.0 : 0.0

        return RamMetrics(
            isSupported: true,
            totalBytes: total,
            usedBytes: used,
            freeBytes: free,
            usagePercent: pct,
            activeBytes: active,
            wiredBytes: wired,
            compressedBytes: compressed
        )
    }

    // MARK: - Storage (ROM / Disk)

    private func readStorageMetrics() -> StorageMetrics {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = lock.withLock({ cachedStorageSample }), (now - cached.uptime) < 20.0 {
            return cached.metrics
        }

        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]

        var totalBytes: Int64 = 0
        var availableBytes: Int64 = 0

        if let vals = try? rootURL.resourceValues(forKeys: keys) {
            totalBytes = Int64(vals.volumeTotalCapacity ?? 0)
            if let important = vals.volumeAvailableCapacityForImportantUsage {
                availableBytes = important
            } else if let avail = vals.volumeAvailableCapacity {
                availableBytes = Int64(avail)
            }
        }

        if totalBytes == 0,
           let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
           let total = (attrs[.systemSize] as? NSNumber)?.int64Value,
           let free = (attrs[.systemFreeSize] as? NSNumber)?.int64Value {
            totalBytes = total
            availableBytes = free
        }

        guard totalBytes > 0 else {
            return StorageMetrics(isSupported: false, totalBytes: 0, usedBytes: 0, availableBytes: 0, usagePercent: 0)
        }

        let usedBytes = max(0, totalBytes - availableBytes)
        let pct = (Double(usedBytes) / Double(totalBytes)) * 100.0
        let result = StorageMetrics(isSupported: true, totalBytes: totalBytes, usedBytes: usedBytes, availableBytes: availableBytes, usagePercent: pct)
        lock.withLock {
            cachedStorageSample = (result, now)
        }
        return result
    }

    // MARK: - Battery

    private func readBatteryMetrics(fallbackTemp: Double?) -> BatteryMetrics {
        var chargePct: Int?
        var isCharging = false
        var externalConnected = false
        var cycleCount: Int?
        var designCap: Int?
        var maxCap: Int?
        var nominalCap: Int?
        var tempCelsius: Double? = fallbackTemp
        var isPresent = false

        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
           let first = sources.first,
           let desc = IOPSGetPowerSourceDescription(snapshot, first)?.takeUnretainedValue() as? [String: Any] {
            isPresent = true
            if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
               let maxVal = desc[kIOPSMaxCapacityKey as String] as? Int, maxVal > 0 {
                chargePct = Int((Double(cur) / Double(maxVal)) * 100.0)
            }
            isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            if let powerSource = desc[kIOPSPowerSourceStateKey as String] as? String {
                externalConnected = (powerSource == kIOPSACPowerValue as String)
            }
        }

        let batteryService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if batteryService != 0 {
            defer { IOObjectRelease(batteryService) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(batteryService, &propsRef, kCFAllocatorDefault, 0) == kIOReturnSuccess,
               let dict = propsRef?.takeRetainedValue() as? [String: Any] {
                isPresent = true
                if let cc = dict["CycleCount"] as? Int { cycleCount = cc }
                if let ext = dict["ExternalConnected"] as? Bool { externalConnected = ext }
                if let chg = dict["IsCharging"] as? Bool { isCharging = chg }
                if let cur = dict["CurrentCapacity"] as? Int { chargePct = cur }

                if let batData = dict["BatteryData"] as? [String: Any] {
                    designCap = batData["DesignCapacity"] as? Int
                    maxCap = (batData["AppleRawMaxCapacity"] as? Int) ?? (batData["FullChargeCapacity"] as? Int)
                    nominalCap = batData["NominalChargeCapacity"] as? Int
                }
                if designCap == nil { designCap = dict["DesignCapacity"] as? Int }
                if maxCap == nil { maxCap = dict["AppleRawMaxCapacity"] as? Int }

                if let rawTemp = dict["Temperature"] as? Int, rawTemp > 0 {
                    let asCelsiusFromDeciKelvin = (Double(rawTemp) / 10.0) - 273.15
                    let asCelsiusFromCenti = Double(rawTemp) / 100.0
                    if asCelsiusFromDeciKelvin > 0 && asCelsiusFromDeciKelvin < 95 {
                        tempCelsius = asCelsiusFromDeciKelvin
                    } else if asCelsiusFromCenti > 0 && asCelsiusFromCenti < 95 {
                        tempCelsius = asCelsiusFromCenti
                    }
                }
            }
        }

        guard isPresent else {
            return BatteryMetrics(
                isPresent: false,
                chargePercent: nil,
                isCharging: false,
                isExternalPowerConnected: false,
                cycleCount: nil,
                healthPercent: nil,
                condition: nil,
                designCapacityMah: nil,
                maxCapacityMah: nil,
                temperatureCelsius: nil
            )
        }

        let spInfo = readOrFetchAppleBatteryHealth()
        var healthPct = spInfo.healthPercent
        if healthPct == nil, let design = designCap, design > 0 {
            if let nom = nominalCap, nom > 0 {
                healthPct = min(100.0, (Double(nom) / Double(design)) * 100.0)
            } else if let rawMax = maxCap, rawMax > 0 {
                healthPct = min(100.0, (Double(rawMax) / Double(design)) * 100.0)
            }
        }

        return BatteryMetrics(
            isPresent: true,
            chargePercent: chargePct,
            isCharging: isCharging,
            isExternalPowerConnected: externalConnected,
            cycleCount: cycleCount,
            healthPercent: healthPct,
            condition: spInfo.condition ?? "Normal",
            designCapacityMah: designCap,
            maxCapacityMah: maxCap,
            temperatureCelsius: tempCelsius
        )
    }

    private func readOrFetchAppleBatteryHealth() -> (healthPercent: Double?, condition: String?) {
        if let cached = lock.withLock({ cachedAppleBatteryHealth }) {
            return cached
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        proc.arguments = ["SPPowerDataType"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        var parsedHealth: Double?
        var parsedCondition: String?
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            if let text = String(data: data, encoding: .utf8) {
                for line in text.split(whereSeparator: \.isNewline) {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("Maximum Capacity:") {
                        let val = trimmed.replacingOccurrences(of: "Maximum Capacity:", with: "")
                            .replacingOccurrences(of: "%", with: "")
                            .trimmingCharacters(in: .whitespaces)
                        parsedHealth = Double(val)
                    } else if trimmed.hasPrefix("Condition:") {
                        parsedCondition = trimmed.replacingOccurrences(of: "Condition:", with: "")
                            .trimmingCharacters(in: .whitespaces)
                    }
                }
            }
        } catch {
            // Ignore gracefully if restricted
        }

        let result = (parsedHealth, parsedCondition)
        lock.withLock {
            cachedAppleBatteryHealth = result
        }
        return result
    }

    // MARK: - Network Upload / Download (64-bit NET_RT_IFLIST2)

    private func readNetworkMetrics() -> NetworkMetrics {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len: size_t = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else {
            return .unsupported
        }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0, len > 0 else {
            return .unsupported
        }

        var physicalRx: UInt64 = 0
        var physicalTx: UInt64 = 0
        var fallbackRx: UInt64 = 0
        var fallbackTx: UInt64 = 0
        var primaryName: String?
        var maxPrimaryTraffic: UInt64 = 0
        var foundAnyUpInterface = false

        buf.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let msgLen = Int(hdr.ifm_msglen)
                guard msgLen > 0, offset + msgLen <= len else { break }

                if hdr.ifm_type == UInt8(RTM_IFINFO2), offset + MemoryLayout<if_msghdr2>.size <= len {
                    let hdr2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let flags = hdr2.ifm_flags
                    let isUp = (flags & IFF_UP) != 0
                    let isLoopback = (flags & IFF_LOOPBACK) != 0
                    if isUp && !isLoopback {
                        var nameBuf = [CChar](repeating: 0, count: Int(IFNAMSIZ) + 1)
                        if_indextoname(UInt32(hdr2.ifm_index), &nameBuf)
                        let bytes = nameBuf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
                        let name = String(decoding: bytes, as: UTF8.self)
                        let rx = hdr2.ifm_data.ifi_ibytes
                        let tx = hdr2.ifm_data.ifi_obytes

                        foundAnyUpInterface = true
                        if name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("ppp") {
                            physicalRx &+= rx
                            physicalTx &+= tx
                            let combined = rx &+ tx
                            if combined >= maxPrimaryTraffic {
                                maxPrimaryTraffic = combined
                                primaryName = name
                            }
                        } else if !name.hasPrefix("awdl")
                                    && !name.hasPrefix("llw")
                                    && !name.hasPrefix("nan")
                                    && !name.hasPrefix("anpi")
                                    && !name.hasPrefix("utun")
                                    && !name.hasPrefix("bridge") {
                            fallbackRx &+= rx
                            fallbackTx &+= tx
                            if primaryName == nil {
                                primaryName = name
                            }
                        }
                    }
                }
                offset += msgLen
            }
        }

        guard foundAnyUpInterface else {
            return .unsupported
        }

        let totalRx = physicalRx > 0 || physicalTx > 0 ? physicalRx : fallbackRx
        let totalTx = physicalRx > 0 || physicalTx > 0 ? physicalTx : fallbackTx
        let nowUptime = ProcessInfo.processInfo.systemUptime

        let rate: (down: Double, up: Double, sampled: Bool) = lock.withLock {
            defer {
                previousNetworkSample = (totalRx, totalTx, nowUptime)
            }
            guard let prev = previousNetworkSample else {
                return (0, 0, false)
            }
            let elapsed = nowUptime - prev.uptime
            guard elapsed > 0.01 else {
                return (0, 0, true)
            }
            let deltaRx = totalRx >= prev.rxBytes ? (totalRx - prev.rxBytes) : 0
            let deltaTx = totalTx >= prev.txBytes ? (totalTx - prev.txBytes) : 0
            return (Double(deltaRx) / elapsed, Double(deltaTx) / elapsed, true)
        }

        return NetworkMetrics(
            isSupported: true,
            isSampled: rate.sampled,
            downloadBytesPerSec: rate.down,
            uploadBytesPerSec: rate.up,
            totalReceivedBytes: totalRx,
            totalSentBytes: totalTx,
            primaryInterface: primaryName
        )
    }

    // MARK: - Thermal Sensors (IOHIDEventSystemClient)

    private func currentThermalStateLabel() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Normal"
        }
    }

    private func readThermalMetrics() -> ThermalMetrics {
        let thermalStateLabel = currentThermalStateLabel()
        let rawSensors = queryIOHIDThermalSensors()

        var grouped: [String: (category: String, sum: Double, count: Int)] = [:]
        var cpuTemps: [Double] = []
        var gpuTemps: [Double] = []
        var ssdTemps: [Double] = []
        var batteryTemps: [Double] = []

        for (name, temp) in rawSensors {
            let lower = name.lowercased()
            let category: String
            if lower.contains("pmu tdie") || lower.contains("cpu") || lower.hasPrefix("tc") || lower.hasPrefix("tp") {
                category = "CPU"
                cpuTemps.append(temp)
            } else if lower.contains("pmu2 tdie") || lower.contains("gpu") || lower.hasPrefix("tg") {
                category = "GPU"
                gpuTemps.append(temp)
            } else if lower.contains("nand") || lower.contains("ssd") {
                category = "Storage"
                ssdTemps.append(temp)
            } else if lower.contains("battery") || lower.hasPrefix("tb") {
                category = "Battery"
                batteryTemps.append(temp)
            } else {
                category = "Board"
            }

            if var existing = grouped[name] {
                existing.sum += temp
                existing.count += 1
                grouped[name] = existing
            } else {
                grouped[name] = (category, temp, 1)
            }
        }

        let readings = grouped.map { name, info in
            ThermalSensorReading(
                id: name,
                name: name,
                category: info.category,
                celsius: info.sum / Double(info.count)
            )
        }.sorted { lhs, rhs in
            if lhs.category != rhs.category {
                return lhs.category < rhs.category
            }
            return lhs.celsius > rhs.celsius
        }

        return ThermalMetrics(
            cpuCelsius: cpuTemps.isEmpty ? nil : (cpuTemps.reduce(0, +) / Double(cpuTemps.count)),
            gpuCelsius: gpuTemps.isEmpty ? nil : (gpuTemps.reduce(0, +) / Double(gpuTemps.count)),
            ssdCelsius: ssdTemps.isEmpty ? nil : (ssdTemps.reduce(0, +) / Double(ssdTemps.count)),
            batteryCelsius: batteryTemps.isEmpty ? nil : (batteryTemps.reduce(0, +) / Double(batteryTemps.count)),
            thermalStateLabel: thermalStateLabel,
            sensors: readings
        )
    }

    private func queryIOHIDThermalSensors() -> [(name: String, celsius: Double)] {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else {
            return []
        }
        defer { dlclose(handle) }

        guard
            let createSym = dlsym(handle, "IOHIDEventSystemClientCreate"),
            let matchSym = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
            let copyServicesSym = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
            let copyPropSym = dlsym(handle, "IOHIDServiceClientCopyProperty"),
            let copyEventSym = dlsym(handle, "IOHIDServiceClientCopyEvent"),
            let getFloatSym = dlsym(handle, "IOHIDEventGetFloatValue")
        else {
            return []
        }

        typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
        typealias MatchFn = @convention(c) (UnsafeMutableRawPointer?, CFDictionary?) -> Void
        typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
        typealias CopyPropFn = @convention(c) (UnsafeMutableRawPointer?, CFString) -> UnsafeMutableRawPointer?
        typealias CopyEventFn = @convention(c) (UnsafeMutableRawPointer?, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
        typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Double

        let create = unsafeBitCast(createSym, to: CreateFn.self)
        let setMatching = unsafeBitCast(matchSym, to: MatchFn.self)
        let copyServices = unsafeBitCast(copyServicesSym, to: CopyServicesFn.self)
        let copyProp = unsafeBitCast(copyPropSym, to: CopyPropFn.self)
        let copyEvent = unsafeBitCast(copyEventSym, to: CopyEventFn.self)
        let getFloat = unsafeBitCast(getFloatSym, to: GetFloatFn.self)

        guard let clientPtr = create(kCFAllocatorDefault) else { return [] }
        let clientObj = Unmanaged<AnyObject>.fromOpaque(clientPtr).takeRetainedValue()
        let rawClient = Unmanaged.passUnretained(clientObj).toOpaque()

        let match: [String: Any] = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5]
        setMatching(rawClient, match as CFDictionary)

        guard let servicesPtr = copyServices(rawClient) else { return [] }
        let servicesObj = Unmanaged<AnyObject>.fromOpaque(servicesPtr).takeRetainedValue()
        guard let services = servicesObj as? [AnyObject] else { return [] }

        var out: [(String, Double)] = []
        for s in services {
            let servicePtr = Unmanaged.passUnretained(s).toOpaque()
            let name: String
            if let propPtr = copyProp(servicePtr, "Product" as CFString) {
                let propObj = Unmanaged<AnyObject>.fromOpaque(propPtr).takeRetainedValue()
                name = (propObj as? String) ?? "Sensor"
            } else {
                name = "Sensor"
            }
            if let evtPtr = copyEvent(servicePtr, 15, 0, 0) {
                let evtObj = Unmanaged<AnyObject>.fromOpaque(evtPtr).takeRetainedValue()
                let rawEvt = Unmanaged.passUnretained(evtObj).toOpaque()
                let temp = getFloat(rawEvt, 15 << 16)
                if temp > 1.0 && temp < 130.0 {
                    out.append((name, temp))
                }
            }
        }
        return out
    }

    // MARK: - Sysctl Helpers

    private func readSysctlString(_ key: String) -> String? {
        var size: size_t = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(key, &buf, &size, nil, 0) == 0 else { return nil }
        let bytes = buf.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private func readSysctlInt(_ key: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(key, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
