import AppKit
import Foundation
import ModelBarCore
import ServiceManagement
import SwiftUI

@main
enum ModelBarEntry {
    @MainActor
    static func main() async {
        switch CommandLine.arguments.dropFirst().first {
        case "--diagnostics":
            await Diagnostics.run()
        case "--require-closed":
            guard let path = CommandLine.arguments.dropFirst(2).first else { exit(EXIT_FAILURE) }
            let bundle = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            let isRunning = NSRunningApplication.runningApplications(withBundleIdentifier: "com.modelbar.app")
                .contains { application in
                    application.processIdentifier != getpid() &&
                        application.bundleURL?.resolvingSymlinksInPath().path == bundle
                }
            if isRunning {
                FileHandle.standardError.write(Data("Quit the installed ModelBar first.\n".utf8))
                exit(EXIT_FAILURE)
            }
        case "--unregister-login":
            do {
                let service = SMAppService.mainApp
                if service.status == .enabled || service.status == .requiresApproval {
                    try await service.unregister()
                }
            } catch {
                FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                exit(EXIT_FAILURE)
            }
        default:
            ModelBarApp.main()
        }
    }
}

struct ModelBarApp: App {
    private let model = DashboardModel()
    private let windows = WindowCoordinator()

    var body: some Scene {
        MenuBarExtra {
            DashboardView(model: model, windows: windows)
        } label: {
            if let title = menuTitle {
                Label(title, systemImage: "memorychip")
                    .labelStyle(.titleOnly)
            } else {
                Label("ModelBar", systemImage: "memorychip")
                    .labelStyle(.iconOnly)
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var menuTitle: String? {
        let p = model.preferences
        guard p.menuFormat != .icon else { return nil }
        let metrics = model.metrics
        let compact = p.menuFormat == .compact
        var parts: [String] = []
        if p.showGPU {
            parts.append((compact ? "" : "GPU ") + Presentation.percent(metrics?.gpu.utilization))
        }
        if p.showRAM {
            let used = Presentation.gigabytes(metrics?.used)
            if compact {
                parts.append("≈\(used) GB")
            } else {
                let total = metrics?.total.map { Int((Double($0) / 1_073_741_824).rounded()).description } ?? "—"
                parts.append("RAM ≈\(used)/\(total) GB")
            }
        }
        if p.showPressure {
            parts.append(model.pressureLabel(metrics?.pressure ?? .unknown))
        }
        return parts.isEmpty ? nil : parts.joined(separator: compact ? " · " : " | ")
    }
}

enum Diagnostics {
    static func run() async {
        let monitor = SystemMonitor()
        let scanner = ServiceMonitor()
        async let scan = scanner.scan(Preferences())
        let sample = await monitor.sample()
        let result = await scan
        print("RAM total=\(sample.total.map(String.init) ?? "unavailable") used_estimate=\(sample.used.map(String.init) ?? "unavailable")")
        print("GPU utilization=\(sample.gpu.utilization.map { String($0) } ?? "unavailable") gpu_in_use=\(sample.gpu.inUseBytes.map(String.init) ?? "unavailable")")
        print("Memory pressure=\(sample.pressure) swap=\(sample.swap.map(String.init) ?? "unavailable")")
        print("Processes visible=\(result.processes.count) with_footprint=\(result.processes.filter { $0.footprint != nil }.count)")
        for service in result.services {
            print("\(service.kind.name) · \(service.endpoint?.description ?? "process") · \(service.state.rawValue) · version \(service.version ?? "unknown") · PID \(service.process.map { String($0.pid) } ?? "unknown") · ports \(service.ports) · model rows \(service.models.count) · \(service.detail.map(String.init(describing:)) ?? "")")
        }
    }
}
