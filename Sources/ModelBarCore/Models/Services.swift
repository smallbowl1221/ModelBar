import Foundation

public enum ProviderKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case comfy, ollama, omlx, lmStudio, mlx, llama, pytorch, pythonAI
    case oxlm // Retained for decoding existing preferences.

    public static let allCases: [Self] = [.comfy, .ollama, .omlx, .lmStudio, .mlx, .llama, .pytorch, .pythonAI]
    public var id: Self { self }
    public var name: String {
        switch self {
        case .comfy: "ComfyUI"
        case .ollama: "Ollama"
        case .omlx: "oMLX"
        case .oxlm: "oXLM"
        case .lmStudio: "LM Studio"
        case .mlx: "MLX / MLX-LM"
        case .llama: "llama.cpp"
        case .pytorch: "PyTorch MPS"
        case .pythonAI: "Python AI"
        }
    }

    public var defaultPort: UInt16? {
        switch self {
        case .comfy: 8188
        case .ollama: 11434
        case .omlx, .mlx: 8000
        case .lmStudio: 1234
        case .llama: 8080
        default: nil
        }
    }

    public var acceptsAPIKey: Bool {
        self == .omlx || self == .lmStudio || self == .llama
    }

    public var allowsTermination: Bool {
        switch self {
        case .comfy, .ollama, .omlx, .oxlm: false
        default: true
        }
    }
}

public enum WorkState: String, Sendable {
    case idle, busy, unloaded, offline, unknown
}

public enum Evidence: String, Sendable {
    case api, process, heuristic
}

public enum UnloadMode: Sendable {
    case idleOnly
    case deferredWithConfirmation
    case manual
}

public struct DetectedModel: Identifiable, Sendable {
    public let id: String
    public let name: String
    public var type: String?
    public var state: WorkState
    public var reportedBytes: UInt64?
    public var gpuBytes: UInt64?
    public var unload: UnloadMode?
}

public struct ServiceSnapshot: Identifiable, Sendable {
    public var id: String {
        if let endpoint { return "\(kind.rawValue):\(endpoint)" }
        if let process { return "\(kind.rawValue):\(process.pid):\(process.id.startSeconds):\(process.id.startMicroseconds)" }
        return kind.rawValue
    }
    public let kind: ProviderKind
    public let endpoint: LocalEndpoint?
    public var process: ProcessMetrics?
    public var state: WorkState
    public var evidence: Evidence
    public var models: [DetectedModel] = []
    public var serviceUnload: UnloadMode?
    public var version: String?
    public var gpuDetail: String?
    public var detail: ProviderError?

    public var ports: [UInt16] {
        if let endpoint { return [endpoint.port] }
        return process?.ports ?? []
    }
}

public struct ProviderSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var host: String
    public var port: UInt16?

    public init(enabled: Bool = true, host: String = "localhost", port: UInt16? = nil) {
        self.enabled = enabled
        self.host = host
        self.port = port
    }
}

public struct LocalEndpoint: Hashable, Sendable, CustomStringConvertible {
    public let host: String
    public let port: UInt16

    public init?(host: String, port: UInt16) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch host {
        case "localhost", "127.0.0.1": self.host = "127.0.0.1"
        case "::1", "[::1]": self.host = "[::1]"
        default: return nil
        }
        guard port > 0 else { return nil }
        self.port = port
    }

    public var description: String { "\(host):\(port)" }

    public func url(path: String) -> URL {
        // Host and port are constrained at initialization. Providers supply fixed paths.
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = Int(port)
        components.path = path
        return components.url!
    }
}
