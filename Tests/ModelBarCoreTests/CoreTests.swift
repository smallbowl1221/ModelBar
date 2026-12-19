import Testing
@testable import ModelBarCore

@Test func localEndpoints() throws {
    let local = try #require(LocalEndpoint(host: "localhost", port: 8188))
    #expect(local.url(path: "/queue").absoluteString == "http://127.0.0.1:8188/queue")
    let ipv6 = try #require(LocalEndpoint(host: "::1", port: 8188))
    #expect(ipv6.url(path: "/queue").absoluteString == "http://[::1]:8188/queue")
    #expect(LocalEndpoint(host: "example.com", port: 8188) == nil)
    #expect(LocalEndpoint(host: "127.0.0.1@example.invalid", port: 8188) == nil)
    #expect(LocalEndpoint(host: "localhost", port: 0) == nil)
}

import Foundation

private actor StubHTTP: LocalHTTP {
    struct Call: Sendable {
        var path: String
        var token: String?
        var body: Data?
    }

    var responses: [String: [String]]
    private(set) var calls: [Call] = []

    init(_ responses: [String: [String]]) { self.responses = responses }

    func request(_ endpoint: LocalEndpoint, path: String, token: String?, body: Data?) throws -> Data {
        calls.append(Call(path: path, token: token, body: body))
        guard let response = responses[path]?.first else { throw ProviderError.http(404) }
        responses[path]?.removeFirst()
        return Data(response.utf8)
    }
}

private let comfyStats = #"{"system":{"comfyui_version":"0.49.0"},"devices":[{"name":"mps","type":"mps"}]}"#
private let emptyQueue = #"{"queue_running":[],"queue_pending":[]}"#
private let queued = #"{"queue_running":[],"queue_pending":[["queued-workflow"]]}"#

@Test func comfyRejectsNewlyQueuedWork() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 8188))
    let http = StubHTTP(["/system_stats": [comfyStats, comfyStats], "/queue": [emptyQueue, queued]])
    let provider = ComfyProvider(http: http)
    let target = ProviderTarget(endpoint: endpoint)
    let observed = try await provider.scan(target)
    #expect(observed.state == .idle)
    await #expect(throws: ProviderError.busy) {
        try await provider.unload(nil, at: target, confirmedDeferred: false)
    }
    #expect(await http.calls.map(\.path) == ["/system_stats", "/queue", "/system_stats", "/queue"])
}

@Test func comfySendsOnlyDocumentedFreeFlagsAndReportsAcceptance() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 8188))
    let http = StubHTTP(["/system_stats": [comfyStats], "/queue": [emptyQueue], "/free": [""]])
    let provider = ComfyProvider(http: http)
    #expect(try await provider.unload(nil, at: ProviderTarget(endpoint: endpoint), confirmedDeferred: false) == .accepted)
    let posted = try #require(await http.calls.last?.body)
    #expect(try JSONDecoder().decode([String: Bool].self, from: posted) == ["unload_models": true, "free_memory": true])
}

@Test func malformedComfyQueueNeverTriggersPost() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 8188))
    let badQueue = #"{"queue_running":[],"queue_pending":null}"#
    let http = StubHTTP(["/system_stats": [comfyStats], "/queue": [badQueue]])
    let provider = ComfyProvider(http: http)
    await #expect(throws: ProviderError.invalidResponse) {
        try await provider.unload(nil, at: ProviderTarget(endpoint: endpoint), confirmedDeferred: false)
    }
    #expect(await http.calls.allSatisfy { $0.body == nil })
}

@Test func ollamaRequiresConfirmationAndChecksModelDisappeared() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 11434))
    let loaded = #"{"models":[{"name":"local:latest","size":1024,"size_vram":512,"details":{"family":"test"}}]}"#
    let http = StubHTTP(["/api/ps": [loaded, loaded, #"{"models":[]}"#],
                         "/api/generate": [#"{"done":true,"done_reason":"unload"}"#]])
    let provider = OllamaProvider(http: http)
    let target = ProviderTarget(endpoint: endpoint)
    let service = try await provider.scan(target)
    #expect(service.models.first?.state == .unknown)
    #expect(service.models.first?.reportedBytes == 1024)
    #expect(service.models.first?.gpuBytes == 512)
    await #expect(throws: ProviderError.unknownActivity) {
        try await provider.unload("local:latest", at: target, confirmedDeferred: false)
    }
    #expect(try await provider.unload("local:latest", at: target, confirmedDeferred: true) == .verified)
    let post = try #require(await http.calls.first(where: { $0.path == "/api/generate" })?.body)
    let json = try #require(JSONSerialization.jsonObject(with: post) as? [String: Any])
    #expect(json["keep_alive"] as? Int == 0)
    #expect(json["model"] as? String == "local:latest")
    #expect(json["prompt"] == nil)
}

@Test func omlxListsOnlyLoadedModelsWithUnknownActivityWhenCountersAreMissing() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 8000))
    let http = StubHTTP(["/api/status": [#"{"version":"0.8.6rc2","loaded_models":["local-model"],"active_requests":0}"#],
                         "/v1/models/status": [#"{"models":[{"id":"local-model","model_type":"llm","estimated_size":2048},{"id":"catalog-only","model_type":"llm"}]}"#]])
    let provider = OMLXProvider(http: http)
    let target = ProviderTarget(endpoint: endpoint)
    let report = try await provider.scan(target)
    #expect(report.state == .unknown)
    #expect(report.models.map(\.id) == ["local-model"])
    #expect(report.models.first?.type == "llm")
    #expect(report.models.first?.reportedBytes == nil)
    #expect(report.models.first?.unload == .manual)
    #expect(await http.calls.allSatisfy { $0.body == nil })
}

@Test func omlxManualUnloadWorksWhileBusyAndVerifiesModelRemoval() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 8000))
    let loaded = #"{"version":"0.8.6rc2","loaded_models":["local-model","other-model"],"models_loading":0,"active_requests":1,"waiting_requests":0}"#
    let remaining = #"{"version":"0.8.6rc2","loaded_models":["other-model"],"models_loading":0,"active_requests":0,"waiting_requests":0}"#
    let http = StubHTTP(["/api/status": [loaded, loaded, remaining],
                         "/v1/models/status": [#"{"models":[]}"#],
                         "/v1/models/local-model/unload": [#"{"status":"unloading","model_id":"local-model"}"#]])
    let target = ProviderTarget(endpoint: endpoint, token: "fixture-token")
    let provider = OMLXProvider(http: http)
    let service = try await provider.scan(target)
    #expect(service.state == .busy)
    let request = ReleaseRequest(service: service, modelID: "local-model", token: target.token)
    #expect(try await ServiceMonitor(http: http).unload(request) == .verified)
    let calls = await http.calls
    #expect(calls.map(\.path) == ["/api/status", "/v1/models/status", "/v1/models/local-model/unload",
                                 "/api/status", "/api/status"])
    #expect(calls.filter { $0.body != nil }.map(\.path) == ["/v1/models/local-model/unload"])
    #expect(calls.allSatisfy { $0.token == "fixture-token" })
}

@Test func omlxReportsPendingWhenAcceptedUnloadCannotBeConfirmed() async throws {
    let endpoint = try #require(LocalEndpoint(host: "localhost", port: 8000))
    let http = StubHTTP(["/v1/models/local-model/unload": [#"{"status":"ok","model_id":"local-model"}"#]])
    let outcome = try await OMLXProvider(http: http)
        .unload("local-model", at: ProviderTarget(endpoint: endpoint), confirmedDeferred: false)
    #expect(outcome == .pending)
    #expect(await http.calls.map(\.path) == ["/v1/models/local-model/unload", "/api/status"])
}

@Test func processHintsDistinguishFrameworksAndPlainPython() {
    #expect(ProcessClassifier.classify(executable: "/opt/python3", arguments: ["python3", "main.py"],
                                      directory: "/opt/example/ComfyUI") == .comfy)
    #expect(ProcessClassifier.classify(executable: "/Applications/oMLX.app/Contents/MacOS/oMLX", arguments: []) == .omlx)
    #expect(!ProviderKind.allCases.contains(.oxlm))
    #expect(ProcessClassifier.classify(executable: "/opt/python3", arguments: ["python3", "-m", "mlx_lm.server"]) == .mlx)
    #expect(ProcessClassifier.classify(executable: "/opt/python3", arguments: ["python3", "maintain.py"]) == nil)
    #expect(ProcessClassifier.nameHint(["python3", "-m", "mlx_lm.server", "--model", "org/example"]) == "example")
}

@Test func intervalsAreNormalized() {
    var preferences = Preferences()
    preferences.systemInterval = 0
    preferences.serviceInterval = 999
    preferences.normalize()
    #expect(preferences.systemInterval == 1)
    #expect(preferences.serviceInterval == 300)
}

@Test func newPreferencesUseAnIconOnlyMenuBar() {
    #expect(Preferences().menuFormat == .icon)
}
