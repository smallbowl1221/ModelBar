import Foundation

public struct ScanResult: Sendable {
    public let services: [ServiceSnapshot]
    public let processes: [ProcessMetrics]
}

public struct ServiceMonitor: Sendable {
    private let providers: [ProviderKind: any ModelProvider]
    private let processes: ProcessMonitor

    public init(http: any LocalHTTP = LoopbackHTTP(), processes: ProcessMonitor = ProcessMonitor()) {
        let adapters: [any ModelProvider] = [
            ComfyProvider(http: http), OllamaProvider(http: http), OMLXProvider(http: http),
            LMStudioProvider(http: http), MLXProvider(http: http), LlamaProvider(http: http)
        ]
        providers = Dictionary(uniqueKeysWithValues: adapters.map { ($0.kind, $0) })
        self.processes = processes
    }

    public func scan(_ preferences: Preferences, tokens: [ProviderKind: String] = [:]) async -> ScanResult {
        let processes = await processes.sample()
        let services = await withTaskGroup(of: [ServiceSnapshot].self) { group in
            for kind in ProviderKind.allCases where preferences.provider(kind).enabled {
                let settings = preferences.provider(kind)
                let adapter = providers[kind]
                group.addTask {
                    await scan(kind: kind, adapter: adapter, settings: settings,
                               token: tokens[kind], processes: processes)
                }
            }
            var services: [ServiceSnapshot] = []
            for await rows in group { services.append(contentsOf: rows) }
            return services.sorted { left, right in
                if left.state != .offline && right.state == .offline { return true }
                if left.state == .offline && right.state != .offline { return false }
                if left.kind.name != right.kind.name { return left.kind.name < right.kind.name }
                return left.id < right.id
            }
        }
        return ScanResult(services: services, processes: processes)
    }

    func scan(kind: ProviderKind, adapter: (any ModelProvider)?, settings: ProviderSettings,
              token: String?, processes: [ProcessMetrics]) async -> [ServiceSnapshot] {
        let candidates = processes.filter { $0.provider == kind }
        let fallback = ProcessProvider(kind: kind)
        guard let adapter else { return candidates.map(fallback.snapshot) }

        let configured = settings.port.flatMap { LocalEndpoint(host: settings.host, port: $0) }
        var endpoints = configured.map { [$0] } ?? []
        let discoveredPorts = Set(candidates.flatMap(\.ports)).sorted()
        for port in discoveredPorts.prefix(3) {
            if let endpoint = LocalEndpoint(host: settings.host, port: port), !endpoints.contains(endpoint) {
                endpoints.append(endpoint)
            }
        }
        var results: [ServiceSnapshot] = []
        var linked = Set<ProcessIdentity>()
        var failed: ServiceSnapshot?
        for endpoint in endpoints {
            if Task.isCancelled { break }
            let typed = candidates.filter { $0.ports.contains(endpoint.port) }
            let unnamed = processes.filter { $0.ports.contains(endpoint.port) && $0.provider == nil }
            let process = typed.count == 1 ? typed.first : (typed.isEmpty && unnamed.count == 1 ? unnamed.first : nil)
            do {
                let row = try await adapter.scan(ProviderTarget(endpoint: endpoint, token: token, process: process))
                results.append(row)
                if let process { linked.insert(process.id) }
            } catch let error {
                if let process, process.provider == kind {
                    results.append(ServiceSnapshot(
                        kind: kind, endpoint: endpoint, process: process, state: .unknown,
                        evidence: .heuristic, version: process.installedVersion,
                        detail: error as? ProviderError ?? .invalidResponse
                    ))
                    linked.insert(process.id)
                } else if endpoint == configured {
                    let state: WorkState = (error as? ProviderError) == .unavailable ? .offline : .unknown
                    failed = ServiceSnapshot(kind: kind, endpoint: endpoint, state: state, evidence: .api,
                                             detail: error as? ProviderError ?? .invalidResponse)
                }
            }
        }

        let servicePIDs = Set(results.compactMap { $0.process?.pid })
        let remaining = candidates.filter { !linked.contains($0.id) }
        results.append(contentsOf: remaining.filter { process in
            !hasServiceAncestor(process, among: remaining, servicePIDs: servicePIDs)
        }.map(fallback.snapshot))
        if results.isEmpty, let failed, kind != .mlx && kind != .llama { results.append(failed) }
        return kind == .omlx ? consolidateOMLX(results, processes: processes) : results
    }

    private func consolidateOMLX(_ rows: [ServiceSnapshot], processes: [ProcessMetrics]) -> [ServiceSnapshot] {
        let byPID = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var preferred: [ProcessIdentity: ServiceSnapshot] = [:]
        var unlinked: [ServiceSnapshot] = []

        for row in rows {
            guard var process = row.process else {
                unlinked.append(row)
                continue
            }
            var root = process.id
            // The app launcher and its API process share an oMLX ancestor. Keep the API row.
            for _ in 0..<8 {
                guard let parent = byPID[process.parent], parent.pid > 1, parent.uid == process.uid,
                      (parent.id.startSeconds, parent.id.startMicroseconds) <=
                        (process.id.startSeconds, process.id.startMicroseconds) else { break }
                if parent.provider == .omlx { root = parent.id }
                process = parent
            }
            if let current = preferred[root], omlxRank(current) >= omlxRank(row) { continue }
            preferred[root] = row
        }
        return unlinked + Array(preferred.values)
    }

    private func omlxRank(_ service: ServiceSnapshot) -> Int {
        if service.evidence == .api { return service.detail == nil ? 3 : 2 }
        return service.endpoint == nil ? 0 : 1
    }

    private func hasServiceAncestor(_ process: ProcessMetrics, among candidates: [ProcessMetrics],
                                    servicePIDs: Set<Int32>) -> Bool {
        // Runners that listen independently keep their own row. For non-listeners the detailed
        // process view still lists their footprints individually.
        guard process.ports.isEmpty else { return false }
        var parent = process.parent
        for _ in 0..<8 {
            if servicePIDs.contains(parent) { return true }
            guard let ancestor = candidates.first(where: { $0.pid == parent }) else { return false }
            parent = ancestor.parent
        }
        return false
    }

    func currentState(_ service: ServiceSnapshot, token: String? = nil) async -> WorkState {
        guard let endpoint = service.endpoint, let provider = providers[service.kind] else { return .unknown }
        let target = ProviderTarget(endpoint: endpoint, token: token, process: service.process)
        return (try? await provider.scan(target))?.state ?? .unknown
    }

    public func unload(_ request: ReleaseRequest) async throws -> UnloadOutcome {
        guard request.selection != .allModels,
              let endpoint = request.service.endpoint, let provider = providers[request.service.kind] else {
            throw ProviderError.unsupported
        }
        let mode: UnloadMode?
        var busy = request.service.state == .busy
        if let modelID = request.modelID {
            guard let model = request.service.models.first(where: { $0.id == modelID }) else {
                throw ProviderError.noLongerLoaded
            }
            busy = busy || model.state == .busy
            mode = model.unload
        } else {
            mode = request.service.serviceUnload
        }
        if busy, mode != .manual { throw ProviderError.busy }
        switch mode {
        case .idleOnly:
            break // The adapter obtains a fresh state immediately before its POST.
        case .deferredWithConfirmation:
            guard request.confirmedDeferred else { throw ProviderError.unknownActivity }
        case .manual:
            break
        case nil:
            throw ProviderError.unsupported
        }
        return try await provider.unload(request.modelID, at: ProviderTarget(endpoint: endpoint, token: request.token,
                                             process: request.service.process), confirmedDeferred: request.confirmedDeferred)
    }

    func unloadAll(_ request: ReleaseRequest) async throws -> [ReleaseResult] {
        guard request.selection == .allModels, request.service.serviceUnload == .manual,
              let endpoint = request.service.endpoint, let provider = providers[request.service.kind] else {
            throw ProviderError.unsupported
        }
        let target = ProviderTarget(endpoint: endpoint, token: request.token, process: request.service.process)
        return try await provider.unloadAll(at: target)
    }
}
