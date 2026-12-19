import CoreFoundation
import Foundation
import IOKit

final class GPUMonitor {
    private var accelerator: io_service_t = 0

    deinit {
        if accelerator != 0 { IOObjectRelease(accelerator) }
    }

    func sample() -> GPUMetrics {
        if accelerator != 0 {
            if let metrics = read(accelerator) { return metrics }
            IOObjectRelease(accelerator)
            accelerator = 0
        }

        for serviceClass in ["AGXAccelerator", "IOAccelerator"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(serviceClass), &iterator) == KERN_SUCCESS else {
                continue
            }
            defer { IOObjectRelease(iterator) }
            var service = IOIteratorNext(iterator)
            while service != 0 {
                if let metrics = read(service) {
                    accelerator = service
                    return metrics
                }
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
        }
        return GPUMetrics()
    }

    private func read(_ service: io_service_t) -> GPUMetrics? {
        let value = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                                                    kCFAllocatorDefault, 0)?.takeRetainedValue()
        guard let fields = value as? NSDictionary else { return nil }
        let utilization = (fields["Device Utilization %"] as? NSNumber).flatMap { number -> Double? in
            let value = number.doubleValue
            return (0...100).contains(value) ? value : nil
        }
        let inUse = (fields["In use system memory"] as? NSNumber).flatMap(nonnegative)
        let allocated = (fields["Alloc system memory"] as? NSNumber).flatMap(nonnegative)
        guard utilization != nil || inUse != nil || allocated != nil else { return nil }
        return GPUMetrics(utilization: utilization, inUseBytes: inUse, allocatedBytes: allocated)
    }

    private func nonnegative(_ number: NSNumber) -> UInt64? {
        number.int64Value < 0 ? nil : number.uint64Value
    }
}
