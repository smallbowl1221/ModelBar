import Foundation
import ModelBarNative

public actor SystemMonitor {
    private let gpu = GPUMonitor()
    private var lastCPU: [UInt32]?
    private var eventPressure: Pressure?
    private nonisolated let source: any DispatchSourceMemoryPressure

    public init() {
        source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical],
                                                         queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let event = self.source.data
            let pressure: Pressure = event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal
            Task { await self.received(pressure) }
        }
        source.activate()
    }

    deinit { source.cancel() }

    private func received(_ event: Pressure) { eventPressure = event }

    public func sample() -> SystemMetrics {
        let raw = mb_system()
        let total: UInt64? = raw.total > 0 ? raw.total : nil
        let used: UInt64? = raw.has_vm ? raw.used : nil
        let available = total.flatMap { total in used.flatMap { $0 <= total ? total - $0 : nil } }
        let ticks = [raw.cpu.0, raw.cpu.1, raw.cpu.2, raw.cpu.3]
        var cpu: Double?
        if raw.has_cpu {
            if let lastCPU {
                let delta = zip(ticks, lastCPU).map { UInt64($0 &- $1) }
                let sum = delta.reduce(0, +)
                if sum > 0 { cpu = Double(sum - delta[2]) / Double(sum) * 100 }
            }
            lastCPU = ticks
        }
        return SystemMetrics(
            time: .now, total: total, used: used, available: available,
            app: raw.has_vm ? raw.used - raw.wired - raw.compressed : nil,
            wired: raw.has_vm ? raw.wired : nil, compressed: raw.has_vm ? raw.compressed : nil,
            cached: raw.has_vm ? raw.cached : nil, swap: raw.has_swap ? raw.swap : nil,
            pressure: Pressure(rawValue: Int(raw.pressure)).flatMap { $0 == .unknown ? nil : $0 }
                ?? eventPressure ?? .unknown,
            cpu: cpu, gpu: gpu.sample()
        )
    }
}
