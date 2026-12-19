import Foundation

public enum Pressure: Int, Sendable {
    case unknown = 0, normal = 1, warning = 2, critical = 4
}

public struct GPUMetrics: Sendable {
    public var utilization: Double?
    public var inUseBytes: UInt64?
    public var allocatedBytes: UInt64?
}

public struct SystemMetrics: Sendable {
    public let time: Date
    public let total: UInt64?
    public let used: UInt64?
    public let available: UInt64?
    public let app: UInt64?
    public let wired: UInt64?
    public let compressed: UInt64?
    public let cached: UInt64?
    public let swap: UInt64?
    public let pressure: Pressure
    public let cpu: Double?
    public let gpu: GPUMetrics

    public var usedFraction: Double? {
        guard let used, let total, total > 0, used <= total else { return nil }
        return Double(used) / Double(total)
    }
}

public struct ProcessIdentity: Hashable, Sendable {
    public let pid: Int32
    public let startSeconds: UInt64
    public let startMicroseconds: UInt64
}

public struct ProcessMetrics: Identifiable, Sendable {
    public let id: ProcessIdentity
    public let parent: Int32
    public let uid: UInt32
    public let name: String
    public let footprint: UInt64?
    public let resident: UInt64?
    public let cpuNanoseconds: UInt64?
    public var path: String?
    public var ports: [UInt16] = []
    public var provider: ProviderKind?
    public var modelHint: String?
    public var installedVersion: String?
    public var pid: Int32 { id.pid }
}
