import Foundation

struct LMStudioProvider: ModelProvider {
    let kind = ProviderKind.lmStudio
    let http: any LocalHTTP

    private struct Listing: Decodable, Sendable {
        struct Model: Decodable, Sendable {
            struct Instance: Decodable, Sendable { let id: String }
            let key: String
            let display_name: String?
            let type: String?
            let loaded_instances: [Instance]
        }
        let models: [Model]
    }

    func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        let response = try await http.json(Listing.self, at: target.endpoint, path: "/api/v1/models", token: target.token)
        let models = response.models.flatMap { model in
            model.loaded_instances.map { instance in
                DetectedModel(id: instance.id, name: model.display_name ?? model.key,
                              type: model.type, state: .unknown)
            }
        }
        return ServiceSnapshot(kind: kind, endpoint: target.endpoint, process: target.process,
                               state: models.isEmpty ? .unloaded : .unknown, evidence: .api, models: models)
    }
}

struct LlamaProvider: ModelProvider {
    let kind = ProviderKind.llama
    let http: any LocalHTTP

    private struct Listing: Decodable, Sendable {
        struct Model: Decodable, Sendable {
            struct Status: Decodable, Sendable { let value: String }
            let id: String
            let status: Status?
        }
        let data: [Model]
    }
    private struct Slot: Decodable, Sendable { let is_processing: Bool }

    func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        guard target.process?.provider == kind else { throw ProviderError.unavailable }
        let listing = try await http.json(Listing.self, at: target.endpoint, path: "/models", token: target.token)
        let router = listing.data.contains { $0.status != nil }
        let slots: [Slot]? = router ? nil : try? await http.json([Slot].self, at: target.endpoint, path: "/slots", token: target.token)
        let active = slots?.contains(where: \.is_processing) == true
        let loaded = listing.data.filter { router ? $0.status?.value == "loaded" : true }
        let state: WorkState
        if active || listing.data.contains(where: { $0.status?.value == "loading" }) {
            state = .busy
        } else if loaded.isEmpty {
            state = .unloaded
        } else if let slots, !slots.isEmpty {
            state = .idle
        } else {
            state = .unknown
        }
        return ServiceSnapshot(
            kind: kind, endpoint: target.endpoint, process: target.process, state: state, evidence: .api,
            models: loaded.map { DetectedModel(id: $0.id, name: $0.id, type: "GGUF",
                                               state: state == .idle ? .idle : .unknown) }
        )
    }
}

struct MLXProvider: ModelProvider {
    let kind = ProviderKind.mlx
    let http: any LocalHTTP

    private struct Listing: Decodable, Sendable {
        struct Model: Decodable, Sendable { let id: String }
        let data: [Model]
    }

    func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        guard let process = target.process, process.provider == kind else { throw ProviderError.unavailable }
        let listing = try await http.json(Listing.self, at: target.endpoint, path: "/v1/models", token: target.token)
        // MLX-LM can advertise cached weights or a default model. Residency stays unknown.
        return ServiceSnapshot(kind: kind, endpoint: target.endpoint, process: process, state: .unknown, evidence: .api,
                               models: listing.data.prefix(20).map { DetectedModel(id: $0.id, name: $0.id,
                                                                  type: "MLX", state: .unknown) })
    }
}
