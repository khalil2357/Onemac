import Foundation

public struct RamMetrics: Sendable {
    public let isSupported: Bool
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let freeBytes: UInt64
    public let usagePercent: Double
    public let activeBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64

    public init(
        isSupported: Bool = true,
        totalBytes: UInt64,
        usedBytes: UInt64,
        freeBytes: UInt64,
        usagePercent: Double,
        activeBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64
    ) {
        self.isSupported = isSupported
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.freeBytes = freeBytes
        self.usagePercent = usagePercent
        self.activeBytes = activeBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
    }
}

public struct StorageMetrics: Sendable {
    public let isSupported: Bool
    public let totalBytes: Int64
    public let usedBytes: Int64
    public let availableBytes: Int64
    public let usagePercent: Double

    public init(
        isSupported: Bool = true,
        totalBytes: Int64,
        usedBytes: Int64,
        availableBytes: Int64,
        usagePercent: Double
    ) {
        self.isSupported = isSupported
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
        self.usagePercent = usagePercent
    }
}

public struct BatteryMetrics: Sendable {
    public let isPresent: Bool
    public let chargePercent: Int?
    public let isCharging: Bool
    public let isExternalPowerConnected: Bool
    public let cycleCount: Int?
    public let healthPercent: Double?
    public let condition: String?
    public let designCapacityMah: Int?
    public let maxCapacityMah: Int?
    public let temperatureCelsius: Double?

    public init(
        isPresent: Bool,
        chargePercent: Int?,
        isCharging: Bool,
        isExternalPowerConnected: Bool,
        cycleCount: Int?,
        healthPercent: Double?,
        condition: String?,
        designCapacityMah: Int?,
        maxCapacityMah: Int?,
        temperatureCelsius: Double?
    ) {
        self.isPresent = isPresent
        self.chargePercent = chargePercent
        self.isCharging = isCharging
        self.isExternalPowerConnected = isExternalPowerConnected
        self.cycleCount = cycleCount
        self.healthPercent = healthPercent
        self.condition = condition
        self.designCapacityMah = designCapacityMah
        self.maxCapacityMah = maxCapacityMah
        self.temperatureCelsius = temperatureCelsius
    }
}

public struct ThermalSensorReading: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let category: String
    public let celsius: Double

    public init(id: String, name: String, category: String, celsius: Double) {
        self.id = id
        self.name = name
        self.category = category
        self.celsius = celsius
    }
}

public struct ThermalMetrics: Sendable {
    public let cpuCelsius: Double?
    public let gpuCelsius: Double?
    public let ssdCelsius: Double?
    public let batteryCelsius: Double?
    public let thermalStateLabel: String
    public let sensors: [ThermalSensorReading]

    public var isSupported: Bool {
        cpuCelsius != nil || gpuCelsius != nil || !sensors.isEmpty
    }

    public init(
        cpuCelsius: Double?,
        gpuCelsius: Double?,
        ssdCelsius: Double?,
        batteryCelsius: Double?,
        thermalStateLabel: String,
        sensors: [ThermalSensorReading]
    ) {
        self.cpuCelsius = cpuCelsius
        self.gpuCelsius = gpuCelsius
        self.ssdCelsius = ssdCelsius
        self.batteryCelsius = batteryCelsius
        self.thermalStateLabel = thermalStateLabel
        self.sensors = sensors
    }
}

public struct CpuMetrics: Sendable {
    public let isSupported: Bool
    public let usagePercent: Double
    public let brandName: String
    public let architecture: String
    public let totalCores: Int
    public let performanceCores: Int?
    public let efficiencyCores: Int?
    public let loadAverage1m: Double
    public let uptimeSeconds: TimeInterval

    public init(
        isSupported: Bool = true,
        usagePercent: Double,
        brandName: String,
        architecture: String,
        totalCores: Int,
        performanceCores: Int?,
        efficiencyCores: Int?,
        loadAverage1m: Double,
        uptimeSeconds: TimeInterval
    ) {
        self.isSupported = isSupported
        self.usagePercent = usagePercent
        self.brandName = brandName
        self.architecture = architecture
        self.totalCores = totalCores
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.loadAverage1m = loadAverage1m
        self.uptimeSeconds = uptimeSeconds
    }
}

public struct GpuMetrics: Sendable {
    public let isSupported: Bool
    public let modelName: String?
    public let usagePercent: Double?
    public let rendererUtilizationPercent: Double?
    public let tilerUtilizationPercent: Double?
    public let inUseMemoryBytes: UInt64?
    public let allocatedMemoryBytes: UInt64?

    public init(
        isSupported: Bool,
        modelName: String?,
        usagePercent: Double?,
        rendererUtilizationPercent: Double?,
        tilerUtilizationPercent: Double?,
        inUseMemoryBytes: UInt64?,
        allocatedMemoryBytes: UInt64?
    ) {
        self.isSupported = isSupported
        self.modelName = modelName
        self.usagePercent = usagePercent
        self.rendererUtilizationPercent = rendererUtilizationPercent
        self.tilerUtilizationPercent = tilerUtilizationPercent
        self.inUseMemoryBytes = inUseMemoryBytes
        self.allocatedMemoryBytes = allocatedMemoryBytes
    }

    public static let unsupported = GpuMetrics(
        isSupported: false,
        modelName: nil,
        usagePercent: nil,
        rendererUtilizationPercent: nil,
        tilerUtilizationPercent: nil,
        inUseMemoryBytes: nil,
        allocatedMemoryBytes: nil
    )
}

public struct NetworkMetrics: Sendable {
    public let isSupported: Bool
    public let isSampled: Bool
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double
    public let totalReceivedBytes: UInt64
    public let totalSentBytes: UInt64
    public let primaryInterface: String?

    public init(
        isSupported: Bool,
        isSampled: Bool,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        totalReceivedBytes: UInt64,
        totalSentBytes: UInt64,
        primaryInterface: String?
    ) {
        self.isSupported = isSupported
        self.isSampled = isSampled
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.totalReceivedBytes = totalReceivedBytes
        self.totalSentBytes = totalSentBytes
        self.primaryInterface = primaryInterface
    }

    public static let unsupported = NetworkMetrics(
        isSupported: false,
        isSampled: false,
        downloadBytesPerSec: 0,
        uploadBytesPerSec: 0,
        totalReceivedBytes: 0,
        totalSentBytes: 0,
        primaryInterface: nil
    )
}

public struct HardwareSamplingOptions: Sendable {
    public let cpu: Bool
    public let gpu: Bool
    public let thermals: Bool
    public let ram: Bool
    public let battery: Bool
    public let disk: Bool
    public let network: Bool

    public init(
        cpu: Bool = true,
        gpu: Bool = true,
        thermals: Bool = true,
        ram: Bool = true,
        battery: Bool = true,
        disk: Bool = true,
        network: Bool = true
    ) {
        self.cpu = cpu
        self.gpu = gpu
        self.thermals = thermals
        self.ram = ram
        self.battery = battery
        self.disk = disk
        self.network = network
    }

    public static let all = HardwareSamplingOptions()
}

public struct HardwareSnapshot: Sendable {
    public let capturedAt: Date
    public let cpu: CpuMetrics
    public let gpu: GpuMetrics
    public let ram: RamMetrics
    public let storage: StorageMetrics
    public let battery: BatteryMetrics
    public let thermals: ThermalMetrics
    public let network: NetworkMetrics

    public init(
        capturedAt: Date,
        cpu: CpuMetrics,
        gpu: GpuMetrics,
        ram: RamMetrics,
        storage: StorageMetrics,
        battery: BatteryMetrics,
        thermals: ThermalMetrics,
        network: NetworkMetrics
    ) {
        self.capturedAt = capturedAt
        self.cpu = cpu
        self.gpu = gpu
        self.ram = ram
        self.storage = storage
        self.battery = battery
        self.thermals = thermals
        self.network = network
    }
}
