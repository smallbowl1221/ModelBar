import Foundation

public enum UnloadOutcome: Sendable, Equatable {
    case verified, accepted, pending
}

public struct ProviderTarget: Sendable {
    public let endpoint: LocalEndpoint
    public let token: String?
    public let process: ProcessMetrics?

    public init(endpoint: LocalEndpoint, token: String? = nil, process: ProcessMetrics? = nil) {
        self.endpoint = endpoint
        self.token = token
        self.process = process
    }
}

public protocol ModelProvider: Sendable {
    var kind: ProviderKind { get }
    func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot
    func unload(_ modelID: String?, at target: ProviderTarget, confirmedDeferred: Bool) async throws -> UnloadOutcome
    func unloadAll(at target: ProviderTarget) async throws -> [ReleaseResult]
}

extension ModelProvider {
    public func unload(_ modelID: String?, at target: ProviderTarget, confirmedDeferred: Bool) async throws -> UnloadOutcome {
        throw ProviderError.unsupported
    }

    public func unloadAll(at target: ProviderTarget) async throws -> [ReleaseResult] {
        throw ProviderError.unsupported
    }
}

struct ProcessProvider: ModelProvider {
    let kind: ProviderKind

    func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        guard let process = target.process else { throw ProviderError.unavailable }
        return snapshot(process)
    }

    func snapshot(_ process: ProcessMetrics) -> ServiceSnapshot {
        ServiceSnapshot(kind: kind, endpoint: nil, process: process, state: .unknown,
                        evidence: .heuristic, version: process.installedVersion)
    }
}
