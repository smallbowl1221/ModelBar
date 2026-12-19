import Foundation

public struct ComfyProvider: ModelProvider {
    public let kind = ProviderKind.comfy
    let http: any LocalHTTP
    public init(http: any LocalHTTP) { self.http = http }

    private struct SystemStats: Decodable, Sendable {
        struct System: Decodable, Sendable {
            let comfyui_version: String
        }
        struct Device: Decodable, Sendable {
            let name: String
            let type: String
        }
        let system: System
        let devices: [Device]
    }

    private struct Queue: Decodable, Sendable {
        private enum CodingKeys: String, CodingKey { case queue_running, queue_pending }
        let state: WorkState
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let running = try container.nestedUnkeyedContainer(forKey: .queue_running)
            let pending = try container.nestedUnkeyedContainer(forKey: .queue_pending)
            guard let runningCount = running.count, let pendingCount = pending.count else {
                throw ProviderError.invalidResponse
            }
            state = runningCount == 0 && pendingCount == 0 ? .idle : .busy
        }
    }

    public func scan(_ target: ProviderTarget) async throws -> ServiceSnapshot {
        let stats = try await http.json(SystemStats.self, at: target.endpoint, path: "/system_stats", token: target.token)
        let queue = try? await http.json(Queue.self, at: target.endpoint, path: "/queue", token: target.token)
        let dev = stats.devices.first { $0.type.lowercased() != "cpu" }
        return ServiceSnapshot(kind: kind, endpoint: target.endpoint, process: target.process,
                               state: queue?.state ?? .unknown, evidence: .api,
                               serviceUnload: .idleOnly, version: stats.system.comfyui_version,
                               gpuDetail: dev.map { "\($0.name) (\($0.type))" })
    }

    public func unload(_ modelID: String?, at target: ProviderTarget,
                       confirmedDeferred: Bool) async throws -> UnloadOutcome {
        guard modelID == nil else { throw ProviderError.unsupported }
        _ = try await http.json(SystemStats.self, at: target.endpoint, path: "/system_stats", token: target.token)
        let queue = try await http.json(Queue.self, at: target.endpoint, path: "/queue", token: target.token)
        guard queue.state == .idle else { throw ProviderError.busy }
        let body = try JSONEncoder().encode(["unload_models": true, "free_memory": true])
        _ = try await http.request(target.endpoint, path: "/free", token: target.token, body: body)
        // The route queues flags for the worker and provides no completion receipt.
        return .accepted
    }
}
