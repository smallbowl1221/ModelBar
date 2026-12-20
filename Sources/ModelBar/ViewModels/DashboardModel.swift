import AppKit
import Foundation
import ModelBarCore
import Observation
import ServiceManagement
import UserNotifications

@MainActor @Observable
final class DashboardModel {
    var preferences: Preferences {
        didSet {
            if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "preferences") }
            if oldValue.systemInterval != preferences.systemInterval { startSystem() }
            let changed = ProviderKind.allCases.filter { oldValue.provider($0) != preferences.provider($0) }
            if !changed.isEmpty {
                services.removeAll { changed.contains($0.kind) }
                pending = nil
            }
            if oldValue.serviceInterval != preferences.serviceInterval || !changed.isEmpty { startServices() }
        }
    }
    var metrics: SystemMetrics?
    var services: [ServiceSnapshot] = []
    var processes: [ProcessMetrics] = []
    var scanned = false
    var releaseReport: ReleaseReport?
    var performingRelease = false
    var pending: Confirmation?
    var loginStatus = SMAppService.mainApp.status
    var settingsMessage: String?
    private(set) var tokens: [ProviderKind: String] = [:]
    private(set) var credentialsLoaded = false
    private(set) var credentialErrors: [ProviderKind: String] = [:]
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let credentials = KeychainCredentials()
    @ObservationIgnored private let system = SystemMonitor()
    @ObservationIgnored private let scanner = ServiceMonitor()
    @ObservationIgnored private lazy var memory = MemoryManager(system: system, services: scanner)
    @ObservationIgnored private var systemTask: Task<Void, Never>?
    @ObservationIgnored private var serviceTask: Task<Void, Never>?
    @ObservationIgnored private var lastNotification: Date?
    @ObservationIgnored private var lastPressure: Pressure = .unknown

    enum Confirmation: Identifiable {
        case deferred(ServiceSnapshot, DetectedModel)
        case terminate(ServiceSnapshot)

        var id: String {
            switch self {
            case let .deferred(service, item): service.id + item.id
            case let .terminate(service): service.id
            }
        }
    }

    init() {
        var stored = defaults.data(forKey: "preferences").flatMap {
            try? JSONDecoder().decode(Preferences.self, from: $0)
        } ?? Preferences()
        stored.normalize()
        preferences = stored
        startSystem()
        startServices()
        loadCredentials()
    }

    func t(_ chinese: String, _ english: String) -> String {
        preferences.language == .english ? english : chinese
    }

    func workLabel(_ state: WorkState) -> String {
        switch state {
        case .idle: t("閒置", "Idle")
        case .busy: t("推論中／有佇列", "Busy / queued")
        case .unloaded: t("未載入", "Unloaded")
        case .offline: t("離線", "Offline")
        case .unknown: t("未知", "Unknown")
        }
    }

    func pressureLabel(_ pressure: Pressure) -> String {
        switch pressure {
        case .normal: t("正常", "Normal")
        case .warning: t("偏高", "Elevated")
        case .critical: t("嚴重", "Critical")
        case .unknown: t("無法取得", "Unavailable")
        }
    }

    func evidenceLabel(_ evidence: Evidence) -> String {
        switch evidence {
        case .api: t("本機 API", "Local API")
        case .process: t("系統程序量測", "OS process measurement")
        case .heuristic: t("程序辨識・推估", "Process match · inferred")
        }
    }

    private func startSystem() {
        systemTask?.cancel()
        systemTask = Task { [weak self, system] in
            while !Task.isCancelled {
                let metrics = await system.sample()
                guard !Task.isCancelled, let interval = self?.updateSystem(metrics) else { return }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func updateSystem(_ metrics: SystemMetrics) -> Int {
        self.metrics = metrics
        if preferences.notifyPressure, metrics.pressure == .critical, lastPressure != .critical,
           lastNotification.map({ Date().timeIntervalSince($0) >= 600 }) ?? true {
            lastNotification = .now
            let content = UNMutableNotificationContent()
            content.title = t("記憶體壓力嚴重", "Critical memory pressure")
            content.body = t("開啟 ModelBar 查看統一記憶體與模型狀態。", "Open ModelBar to check memory and model status.")
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "critical-pressure",
                                                                        content: content, trigger: nil))
        }
        lastPressure = metrics.pressure
        return preferences.systemInterval
    }

    func startServices() {
        serviceTask?.cancel()
        serviceTask = Task { [weak self, scanner] in
            while !Task.isCancelled {
                guard let preferences = self?.preferences, let tokens = self?.tokens else { return }
                let result = await scanner.scan(preferences, tokens: tokens)
                guard !Task.isCancelled else { return }
                self?.services = result.services
                self?.processes = result.processes
                self?.scanned = true
                try? await Task.sleep(for: .seconds(preferences.serviceInterval))
            }
        }
    }

    private func loadCredentials() {
        Task { [weak self, credentials] in
            var saved: [ProviderKind: String] = [:]
            for kind in ProviderKind.allCases where kind.acceptsAPIKey {
                do {
                    saved[kind] = try await credentials.apiKey(for: kind)
                } catch {
                    self?.credentialErrors[kind] = error.localizedDescription
                }
            }
            guard let self else { return }
            tokens = saved
            credentialsLoaded = true
            if !saved.isEmpty { startServices() }
        }
    }

    func saveProvider(_ kind: ProviderKind, settings: ProviderSettings, token: String) async -> Bool {
        let settingsChanged = preferences.provider(kind) != settings
        if kind.acceptsAPIKey {
            guard credentialsLoaded else { return false }
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = trimmed.isEmpty ? nil : trimmed
            if value != tokens[kind] {
                do {
                    try await credentials.setAPIKey(value, for: kind)
                    tokens[kind] = value
                    credentialErrors[kind] = nil
                } catch {
                    credentialErrors[kind] = error.localizedDescription
                    return false
                }
            }
        }
        preferences.setProvider(kind, settings)
        if !settingsChanged { startServices() }
        return true
    }

    func setNotifications(_ enabled: Bool) {
        if !enabled {
            preferences.notifyPressure = false
            return
        }
        Task {
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                preferences.notifyPressure = granted
                settingsMessage = granted ? nil : t("請在系統設定允許 ModelBar 通知。", "Allow ModelBar notifications in System Settings.")
            } catch {
                settingsMessage = error.localizedDescription
            }
        }
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            settingsMessage = nil
        } catch {
            settingsMessage = error.localizedDescription
        }
        loginStatus = SMAppService.mainApp.status
    }

    func eligible(_ services: [ServiceSnapshot]) -> [ReleaseRequest] {
        services.flatMap { service -> [ReleaseRequest] in
            guard service.state == .idle, preferences.provider(service.kind).enabled else { return [] }
            let token = tokens[service.kind]
            if service.serviceUnload == .idleOnly { return [ReleaseRequest(service: service, token: token)] }
            return service.models.filter { $0.state == .idle && $0.unload == .idleOnly }.map {
                ReleaseRequest(service: service, selection: .model($0.id), token: token)
            }
        }
    }

    func releaseIdle() { execute(eligible(services)) }

    func releaseAllModels(_ service: ServiceSnapshot) {
        guard let current = services.first(where: { $0.id == service.id }), current.serviceUnload == .manual,
              preferences.provider(current.kind).enabled else { return }
        execute([ReleaseRequest(service: current, selection: .allModels, token: tokens[current.kind])])
    }

    func release(_ service: ServiceSnapshot, item: DetectedModel? = nil) {
        guard let current = services.first(where: { $0.id == service.id }),
              preferences.provider(current.kind).enabled else { return }
        if let item, let currentItem = current.models.first(where: { $0.id == item.id }) {
            switch currentItem.unload {
            case .deferredWithConfirmation:
                pending = .deferred(current, currentItem)
                return
            case .manual:
                execute([ReleaseRequest(service: current, selection: .model(currentItem.id), token: tokens[current.kind])])
                return
            default:
                break
            }
        }
        let selection = item.map { ReleaseRequest.Selection.model($0.id) } ?? .service
        execute(eligible([current]).filter { $0.selection == selection })
    }

    func confirm(_ operation: Confirmation) {
        pending = nil
        switch operation {
        case let .deferred(service, item):
            guard let current = services.first(where: { $0.id == service.id }),
                  preferences.provider(current.kind).enabled else { return }
            execute([ReleaseRequest(service: current, selection: .model(item.id), token: tokens[current.kind],
                                    confirmedDeferred: true)])
        case let .terminate(service):
            guard let current = services.first(where: { $0.id == service.id }),
                  preferences.provider(current.kind).enabled, current.process?.id == service.process?.id,
                  !performingRelease else { return }
            performingRelease = true
            let token = tokens[current.kind]
            Task {
                let report = await memory.terminate(current, token: token)
                finish(report)
            }
        }
    }

    private func execute(_ requests: [ReleaseRequest]) {
        guard !requests.isEmpty, !performingRelease else { return }
        performingRelease = true
        Task {
            let report = await memory.release(requests)
            finish(report)
        }
    }

    private func finish(_ report: ReleaseReport?) {
        releaseReport = report
        if let report { metrics = report.after }
        performingRelease = false
        startServices()
    }

    func errorText(_ error: ProviderError) -> String {
        switch error {
        case .unavailable: t("無法連線", "Connection unavailable")
        case .invalidResponse: t("回應格式不相容", "Unexpected response format")
        case let .http(code): t("本機服務回應 HTTP \(code)", "Local service returned HTTP \(code)")
        case let .network(code): t("連線失敗（\(code)）", "Network error (\(code))")
        case .busy: t("服務正在推論或有待處理工作", "The service is busy or has queued work")
        case .unknownActivity: t("無法確認推論狀態", "Inference activity could not be verified")
        case .unsupported: t("不支援安全卸載", "Safe unload unavailable")
        case .noLongerLoaded: t("模型目前未載入", "The model is no longer loaded")
        case .notVerified: t("無法確認卸載結果", "The unload result could not be verified")
        case .neverExited: t("已送出 SIGTERM，程序仍在執行", "SIGTERM was sent and the process is still running")
        case let .system(code): t("終止程序失敗（errno \(code)）", "Termination failed (errno \(code))")
        }
    }
}
