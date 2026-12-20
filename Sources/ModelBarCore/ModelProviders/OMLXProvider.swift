import Foundation

public struct OMLXProvider: ModelProvider {
    public let kind = ProviderKind.omlx
    let http: any LocalHTTP
    public init(http: any LocalHTTP) { self.http = http }

    private struct Status: Decodable, Sendable {
        let version: String
        let loaded_models: [String]
        let models_loading: Int?
        let active_requests: Int?
        let waiting_requests: Int?

        var state: WorkState {
            if (models_loading ?? 0) > 0 || (active_requests ?? 0) > 0 || (waiting_requests ?? 0) > 0 { return .busy }
            guard models_loading == 0, active_requests == 0, waiting_requests == 0 else { return .unknown }
            return loaded_models.isEmpty ? .unloaded : .idle
        }
    }

    private struct Details: Decodable, Sendable {
        struct Model: Decodable, Sendable {
            let id: String
            let model_type: String?
        }
        let models: [Model]
    }

    private struct Health: Decodable, Sendable {
        struct EnginePool: Decodable, Sendable { let loaded_count: Int }
        let engine_pool: EnginePool?
        let pid: Int32
    }

    private struct UnloadReceipt: Decodable, Sendable {
        let status: String
        let model_id: String
    }

    public func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        let status: Status
        do {
            status = try await currentStatus(target)
        } catch let error as ProviderError where error == .http(401) || error == .http(403) {
            guard let process = target.process, process.provider == kind,
                  let health = try? await http.json(Health.self, at: target.endpoint, path: "/health"),
                  health.pid == process.pid else { throw error }
            return ServiceSnapshot(kind: kind, endpoint: target.endpoint, process: process,
                                   state: health.engine_pool?.loaded_count == 0 ? .unloaded : .unknown,
                                   evidence: .api, version: process.installedVersion, detail: error)
        }
        let details = status.loaded_models.isEmpty ? nil :
            try? await http.json(Details.self, at: target.endpoint, path: "/v1/models/status", token: target.token)
        let types = Dictionary((details?.models ?? []).map { ($0.id, $0.model_type) },
                               uniquingKeysWith: { first, _ in first })
        let models = status.loaded_models.map { name in
            // Busy counts are service-wide. Only a fully idle service implies idle models.
            DetectedModel(id: name, name: name, type: types[name] ?? nil,
                          state: status.state == .idle ? .idle : .unknown,
                          unload: unloadPath(for: name) == nil ? nil : .manual)
        }
        return ServiceSnapshot(kind: kind, endpoint: target.endpoint, process: target.process,
                               state: status.state, evidence: .api, models: models,
                               serviceUnload: .manual, version: status.version)
    }

    public func unload(_ modelID: String?, at target: ProviderTarget,
                       confirmedDeferred: Bool) async throws -> UnloadOutcome {
        guard let modelID else { throw ProviderError.unsupported }
        try await requestUnload(modelID, at: target)
        return try await pendingModels([modelID], at: target).isEmpty ? .verified : .pending
    }

    public func unloadAll(at target: ProviderTarget) async throws -> [ReleaseResult] {
        let loaded = try await currentStatus(target).loaded_models
        guard !loaded.isEmpty else { throw ProviderError.noLongerLoaded }
        var errors: [String: ProviderError] = [:]
        for modelID in loaded {
            try Task.checkCancellation()
            do {
                try await requestUnload(modelID, at: target)
            } catch {
                errors[modelID] = error as? ProviderError ?? .notVerified
            }
        }
        let pending = try await pendingModels(Set(loaded).subtracting(errors.keys), at: target)
        return loaded.map { id in
            if let error = errors[id] { return ReleaseResult(name: id, outcome: nil, error: error) }
            return ReleaseResult(name: id, outcome: pending.contains(id) ? .pending : .verified, error: nil)
        }
    }

    private func requestUnload(_ modelID: String, at target: ProviderTarget) async throws {
        guard let path = unloadPath(for: modelID) else { throw ProviderError.unsupported }
        let receipt = try await http.json(UnloadReceipt.self, at: target.endpoint, path: path,
                                          token: target.token, body: Data())
        guard receipt.model_id == modelID, receipt.status == "ok" || receipt.status == "unloading" else {
            throw ProviderError.notVerified
        }
    }

    private func pendingModels(_ modelIDs: Set<String>, at target: ProviderTarget) async throws -> Set<String> {
        var pending = modelIDs
        for attempt in 0..<3 {
            if pending.isEmpty { break }
            if attempt > 0 { try await Task.sleep(for: .milliseconds(500)) }
            guard let status = try? await currentStatus(target) else { break }
            pending = modelIDs.intersection(status.loaded_models)
        }
        return pending
    }

    private func currentStatus(_ target: ProviderTarget) async throws -> Status {
        try await http.json(Status.self, at: target.endpoint, path: "/api/status", token: target.token)
    }

    private func unloadPath(for modelID: String) -> String? {
        // oMLX declares the ID as a single FastAPI path segment.
        guard !modelID.isEmpty, modelID != ".", modelID != "..",
              modelID.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\").union(.controlCharacters)) == nil else {
            return nil
        }
        return "/v1/models/\(modelID)/unload"
    }
}
