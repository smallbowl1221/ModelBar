import Darwin
import Foundation
import ModelBarNative

public enum ProcessClassifier {
    static func classify(executable: String, arguments: [String], directory: String = "") -> ProviderKind? {
        let path = executable.lowercased()
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let command = arguments.joined(separator: " ").lowercased()
        let paths = [path, command, directory.lowercased()].joined(separator: " ")

        if paths.contains("/comfyui/") || paths.contains("/comfyui ") ||
            paths.contains("/comfyui.app/") || paths.hasSuffix("/comfyui") || name == "comfyui" { return .comfy }
        if name == "ollama" || paths.contains("/ollama.app/") { return .ollama }
        if name == "omlx" || paths.contains("/omlx.app/") || command.contains(" -m omlx") { return .omlx }
        if paths.contains("/lm studio.app/") || name == "lm studio" || name == "llmster" ||
            paths.contains("/.lmstudio/") || name == "lms" { return .lmStudio }
        if ["llama-server", "llama-cli", "llama", "llama.cpp"].contains(name) ||
            command.contains("llama_cpp.server") { return .llama }
        if name.hasPrefix("mlx_lm") || name.hasPrefix("mlx-lm") || name.hasPrefix("mlx_vlm") ||
            command.contains("mlx_lm") || command.contains("mlx_vlm") { return .mlx }
        guard isPython(name) else { return nil }
        let torch = ["torch", "pytorch"].contains { command.contains($0) }
        if torch && (command.contains("--device mps") || command.contains("--device=mps") ||
                     command.contains("torch.backends.mps") || command.contains("torch.device") && command.contains("mps")) {
            return .pytorch
        }
        let markers = ["torch", "pytorch", "diffusers", "transformers", "stable-diffusion",
                       "text-generation-webui", "vllm", "langflow", "invokeai", "koboldcpp"]
        return markers.contains(where: command.contains) ? .pythonAI : nil
    }

    static func isPython(_ name: String) -> Bool {
        name.lowercased().hasPrefix("python") || name.lowercased().hasPrefix("uvicorn")
    }

    static func nameHint(_ arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if ["--model", "--model-path", "-m"].contains(argument),
               arguments.indices.contains(index + 1) {
                let value = arguments[index + 1]
                if argument == "-m" && !value.hasSuffix(".gguf") { continue }
                return URL(fileURLWithPath: value).lastPathComponent
            }
            for prefix in ["--model=", "--model-path="] where argument.hasPrefix(prefix) {
                return URL(fileURLWithPath: String(argument.dropFirst(prefix.count))).lastPathComponent
            }
        }
        return nil
    }
}

public actor ProcessMonitor {
    private struct Metadata {
        let name: String
        let path: String?
        let provider: ProviderKind?
        let modelHint: String?
        let version: String?
        let checkPorts: Bool
    }

    private var metadata: [ProcessIdentity: Metadata] = [:]
    private var expiration = ContinuousClock.now
    private var argumentBuffer = [CChar](repeating: 0, count: 256 * 1024)

    public init() {}

    public func sample() -> [ProcessMetrics] {
        let estimate = mb_list_pids(nil, 0)
        var pids = [Int32](repeating: 0, count: max(1024, Int(estimate) + 128))
        var count = Int(pids.withUnsafeMutableBufferPointer { mb_list_pids($0.baseAddress, $0.count) })
        if count == pids.count {
            pids = [Int32](repeating: 0, count: pids.count * 2)
            count = Int(pids.withUnsafeMutableBufferPointer { mb_list_pids($0.baseAddress, $0.count) })
        }

        let now = ContinuousClock.now
        if now >= expiration {
            metadata.removeAll(keepingCapacity: true)
            expiration = now + .seconds(120)
        }
        let ownUID = geteuid()
        var result = pids.prefix(count).compactMap { pid -> ProcessMetrics? in
            var raw = MBProcess()
            guard pid > 0, mb_process(pid, &raw) else { return nil }
            let name = withUnsafeBytes(of: raw.name) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            var process = ProcessMetrics(
                id: ProcessIdentity(pid: pid, startSeconds: raw.start_sec, startMicroseconds: raw.start_usec),
                parent: raw.parent, uid: raw.uid, name: name, footprint: raw.has_usage ? raw.footprint : nil,
                resident: raw.has_resident ? raw.resident : nil,
                cpuNanoseconds: raw.has_usage ? raw.cpu_nanoseconds : nil
            )
            guard raw.uid == ownUID, pid != getpid() else { return process }
            let details: Metadata
            if let cached = metadata[process.id], cached.name == name {
                details = cached
            } else {
                details = describe(pid: pid, name: name)
                metadata[process.id] = details
            }
            process.path = details.path
            process.provider = details.provider
            process.modelHint = details.modelHint
            process.installedVersion = details.version
            if details.checkPorts {
                var ports = [UInt16](repeating: 0, count: 32)
                let portCount = ports.withUnsafeMutableBufferPointer { mb_local_listeners(pid, $0.baseAddress, $0.count) }
                process.ports = Set(ports.prefix(Int(portCount))).sorted()
            }
            return process
        }

        let byPID = Dictionary(result.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        if metadata.count > 1024 {
            metadata = metadata.filter { byPID[$0.key.pid]?.id == $0.key }
        }
        for index in result.indices where result[index].provider == nil && result[index].uid == ownUID {
            guard ProcessClassifier.isPython(result[index].name) else { continue }
            var parent = result[index].parent
            for _ in 0..<8 {
                guard let ancestor = byPID[parent], ancestor.uid == ownUID,
                      ancestor.id.startSeconds <= result[index].id.startSeconds else { break }
                if let provider = ancestor.provider {
                    result[index].provider = provider
                    break
                }
                parent = ancestor.parent
            }
        }
        return result.sorted { ($0.footprint ?? 0) > ($1.footprint ?? 0) }
    }

    private func describe(pid: Int32, name: String) -> Metadata {
        let path = readPath(pid, mb_path)
        let executable = path ?? name
        let basename = executable.split(separator: "/").last.map(String.init) ?? name
        let python = ProcessClassifier.isPython(name) || ProcessClassifier.isPython(basename)
        let known = ProcessClassifier.classify(executable: executable, arguments: [])
        // Inspect arguments only for likely runtimes. Store the classification and model hint, not argv.
        guard python || known != nil else {
            return Metadata(name: name, path: path, provider: nil, modelHint: nil, version: nil, checkPorts: false)
        }
        let size = Int(argumentBuffer.withUnsafeMutableBufferPointer { mb_arguments(pid, $0.baseAddress, $0.count) })
        let arguments = argumentBuffer.withUnsafeBytes { parseArguments($0.prefix(size)) }
        let directory = python ? readPath(pid, mb_working_directory) ?? "" : ""
        let provider = ProcessClassifier.classify(executable: executable, arguments: arguments, directory: directory)
        var version: String?
        if let path, let bundleEnd = path.range(of: ".app/Contents/", options: .caseInsensitive) {
            let bundlePath = String(path[..<bundleEnd.lowerBound]) + ".app"
            version = Bundle(path: bundlePath)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        }
        return Metadata(name: name, path: path, provider: provider, modelHint: ProcessClassifier.nameHint(arguments),
                        version: version, checkPorts: true)
    }

    private func readPath(_ pid: Int32, _ read: (Int32, UnsafeMutablePointer<CChar>?, Int) -> Int32) -> String? {
        var bytes = [CChar](repeating: 0, count: 4096)
        let size = bytes.withUnsafeMutableBufferPointer { read(pid, $0.baseAddress, $0.count) }
        guard size > 0, size < bytes.count else { return nil }
        return bytes.withUnsafeBytes { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private func parseArguments(_ bytes: Slice<UnsafeRawBufferPointer>) -> [String] {
        guard bytes.count > MemoryLayout<Int32>.size else { return [] }
        let count = Int(bytes.loadUnaligned(fromByteOffset: 0, as: Int32.self))
        guard (1...16_384).contains(count) else { return [] }
        let raw = bytes.dropFirst(MemoryLayout<Int32>.size)
        guard let executableEnd = raw.firstIndex(of: 0) else { return [] }
        let start = raw.dropFirst(executableEnd - raw.startIndex + 1).drop(while: { $0 == 0 })
        return start.split(separator: 0, maxSplits: count, omittingEmptySubsequences: false)
            .prefix(count).map { String(decoding: $0, as: UTF8.self) }
    }
}
