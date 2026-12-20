import Darwin
import Foundation
import ModelBarNative

public struct ReleaseRequest: Sendable {
    public enum Selection: Equatable, Sendable {
        case service
        case model(String)
        case allModels
    }

    public let service: ServiceSnapshot
    public let selection: Selection
    public let token: String?
    public let confirmedDeferred: Bool

    var modelID: String? {
        if case let .model(id) = selection { return id }
        return nil
    }

    public init(service: ServiceSnapshot, selection: Selection = .service, token: String? = nil,
                confirmedDeferred: Bool = false) {
        self.service = service
        self.selection = selection
        self.token = token
        self.confirmedDeferred = confirmedDeferred
    }
}

public struct ReleaseResult: Sendable {
    public let name: String
    public let outcome: UnloadOutcome?
    public let error: ProviderError?
}

public struct ReleaseReport: Sendable {
    public let before: SystemMetrics
    public let after: SystemMetrics
    public let results: [ReleaseResult]
}

public actor MemoryManager {
    private let system: SystemMonitor
    private let services: ServiceMonitor
    private var running = false

    public init(system: SystemMonitor, services: ServiceMonitor) {
        self.system = system
        self.services = services
    }

    public func release(_ requests: [ReleaseRequest]) async -> ReleaseReport? {
        guard !running, !requests.isEmpty else { return nil }
        running = true
        defer { running = false }
        let before = await system.sample()
        var results: [ReleaseResult] = []
        for request in requests {
            let name = request.service.models.first { $0.id == request.modelID }?.name ?? request.service.kind.name
            do {
                if request.selection == .allModels {
                    results += try await services.unloadAll(request)
                } else {
                    let outcome = try await services.unload(request)
                    results.append(ReleaseResult(name: name, outcome: outcome, error: nil))
                }
            } catch {
                results.append(ReleaseResult(name: name, outcome: nil, error: error as? ProviderError ?? .notVerified))
            }
        }
        if results.contains(where: { $0.outcome != nil }) { try? await Task.sleep(for: .seconds(2)) }
        return await ReleaseReport(before: before, after: system.sample(), results: results)
    }

    public func terminate(_ service: ServiceSnapshot, token: String? = nil) async -> ReleaseReport? {
        guard !running, service.kind.allowsTermination, service.state != .busy, let process = service.process else {
            return nil
        }
        running = true
        defer { running = false }
        let before = await system.sample()

        // Use a current API result when possible. If the service reports activity, preserve the job.
        if service.endpoint != nil {
            let state = await services.currentState(service, token: token)
            if state == .busy {
                return await ReleaseReport(before: before, after: system.sample(),
                                           results: [ReleaseResult(name: process.name, outcome: nil, error: .busy)])
            }
        }
        let result = mb_terminate(process.pid, process.id.startSeconds, process.id.startMicroseconds)
        if result != 0 {
            return await ReleaseReport(before: before, after: system.sample(),
                                       results: [ReleaseResult(name: process.name, outcome: nil, error: .system(result))])
        }
        var exited = false
        for _ in 0..<6 {
            try? await Task.sleep(for: .milliseconds(400))
            if !isSameProcess(process.id) {
                exited = true
                break
            }
        }
        return await ReleaseReport(before: before, after: system.sample(),
                                   results: [ReleaseResult(name: process.name, outcome: exited ? .verified : nil,
                                                           error: exited ? nil : .neverExited)])
    }

    private func isSameProcess(_ identity: ProcessIdentity) -> Bool {
        var raw = MBProcess()
        return mb_process(identity.pid, &raw) && raw.start_sec == identity.startSeconds &&
            raw.start_usec == identity.startMicroseconds
    }
}
