import Foundation

public struct OllamaProvider: ModelProvider {
    public let kind = ProviderKind.ollama
    let http: any LocalHTTP
    public init(http: any LocalHTTP) { self.http = http }

    private struct Running: Decodable, Sendable {
        struct Model: Decodable, Sendable {
            struct Details: Decodable, Sendable {
                let family: String?
                let format: String?
            }
            let name: String
            let size: UInt64?
            let size_vram: UInt64?
            let details: Details?
        }
        let models: [Model]
    }

    private struct Unload: Encodable {
        let model: String
        let keep_alive = 0
        let stream = false
    }

    private struct Receipt: Decodable, Sendable {
        let done: Bool
        let done_reason: String
    }

    public func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        let response = try await running(target)
        let models = response.models.map { model in
            DetectedModel(id: model.name, name: model.name,
                          type: model.details?.family ?? model.details?.format,
                          state: .unknown, reportedBytes: model.size, gpuBytes: model.size_vram,
                          unload: .deferredWithConfirmation)
        }
        return ServiceSnapshot(kind: kind, endpoint: target.endpoint, process: target.process,
                               state: models.isEmpty ? .unloaded : .unknown, evidence: .api, models: models)
    }

    public func unload(_ modelID: String?, at target: ProviderTarget,
                       confirmedDeferred: Bool) async throws -> UnloadOutcome {
        guard confirmedDeferred else { throw ProviderError.unknownActivity }
        guard let modelID else { throw ProviderError.unsupported }
        let current = try await running(target)
        guard current.models.contains(where: { $0.name == modelID }) else { throw ProviderError.noLongerLoaded }
        let body = try JSONEncoder().encode(Unload(model: modelID))
        let receipt = try await http.json(Receipt.self, at: target.endpoint, path: "/api/generate",
                                          token: target.token, body: body)
        guard receipt.done, receipt.done_reason == "unload" else { throw ProviderError.notVerified }
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(for: .milliseconds(500)) }
            guard let current = try? await running(target) else { return .pending }
            if !current.models.contains(where: { $0.name == modelID }) { return .verified }
        }
        return .pending
    }

    private func running(_ target: ProviderTarget) async throws -> Running {
        try await http.json(Running.self, at: target.endpoint, path: "/api/ps", token: target.token)
    }
}
