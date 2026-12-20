import Combine
import ModelBarCore
import ServiceManagement
import SwiftUI

extension Preferences.Appearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

@MainActor
private final class ViewValue<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

struct DetailsView: View {
    let model: DashboardModel
    @StateObject private var filter = ViewValue("")

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SystemOverview(model: model, detailed: true)
            HStack {
                Text(model.t("程序詳情", "Processes")).font(.headline)
                Spacer()
                TextField(model.t("搜尋名稱、PID 或框架", "Filter name, PID, or framework"), text: $filter.value)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 270)
            }
            Table(filtered) {
                TableColumn(model.t("名稱", "Name")) { Text($0.name) }.width(min: 120, ideal: 200)
                TableColumn("PID") { Text("\($0.pid)") }.width(65)
                TableColumn("PPID") { Text("\($0.parent)") }.width(65)
                TableColumn(model.t("程序足跡", "Footprint")) { Text(Presentation.bytes($0.footprint)) }
                    .width(min: 88, ideal: 110)
                TableColumn("RSS") { Text(Presentation.bytes($0.resident)) }.width(min: 70, ideal: 90)
                TableColumn(model.t("框架", "Framework")) { Text($0.provider?.name ?? "—") }
                    .width(min: 90, ideal: 120)
                TableColumn(model.t("連接埠", "Ports")) { Text($0.ports.map(String.init).joined(separator: ", ")) }
                    .width(min: 65, ideal: 90)
                TableColumn(model.t("執行檔", "Executable")) {
                    Text($0.path ?? "—").truncationMode(.middle).help($0.path ?? "")
                }.width(min: 160, ideal: 240)
            }
            Text(model.t("程序足跡依 macOS 計量，RSS 為常駐頁面；共享頁面可能影響兩者與全機總量的比較。",
                         "macOS reports per-process footprint and resident pages. Shared pages affect comparison with system totals."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 850, minHeight: 560)
        .preferredColorScheme(model.preferences.appearance.colorScheme)
    }

    private var filtered: [ProcessMetrics] {
        let query = filter.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return model.processes }
        return model.processes.filter {
            $0.name.localizedCaseInsensitiveContains(query) ||
                $0.provider?.name.localizedCaseInsensitiveContains(query) == true ||
                String($0.pid).contains(query)
        }
    }
}

struct SettingsView: View {
    @Bindable var model: DashboardModel
    @StateObject private var selected = ViewValue(ProviderKind.comfy)

    var body: some View {
        TabView {
            Form {
                Section(model.t("選單列", "Menu bar")) {
                    Picker(model.t("格式", "Format"), selection: $model.preferences.menuFormat) {
                        Text(model.t("完整文字", "Full text")).tag(Preferences.MenuFormat.text)
                        Text(model.t("精簡文字", "Compact text")).tag(Preferences.MenuFormat.compact)
                        Text(model.t("僅圖示", "Icon only")).tag(Preferences.MenuFormat.icon)
                    }
                    Group {
                        Toggle(model.t("GPU 使用率", "GPU utilization"), isOn: $model.preferences.showGPU)
                        Toggle(model.t("統一記憶體", "Unified memory"), isOn: $model.preferences.showRAM)
                        Toggle(model.t("記憶體壓力", "Memory pressure"), isOn: $model.preferences.showPressure)
                    }
                    .disabled(model.preferences.menuFormat == .icon)
                }
                Section(model.t("更新與系統整合", "Polling & system integration")) {
                    Stepper(model.t("系統取樣每 \(model.preferences.systemInterval) 秒",
                                    "System sampling every \(model.preferences.systemInterval) s"),
                            value: $model.preferences.systemInterval, in: 1...60)
                    Stepper(model.t("服務掃描每 \(model.preferences.serviceInterval) 秒",
                                    "Service scan every \(model.preferences.serviceInterval) s"),
                            value: $model.preferences.serviceInterval, in: 5...300)
                    Toggle(model.t("嚴重記憶體壓力通知", "Critical memory pressure notifications"),
                           isOn: Binding(get: { model.preferences.notifyPressure }, set: model.setNotifications))
                    Toggle(model.t("登入時自動啟動", "Launch at login"), isOn: Binding(
                        get: { model.loginStatus == .enabled || model.loginStatus == .requiresApproval },
                        set: model.setLogin
                    ))
                    if model.loginStatus == .requiresApproval {
                        Button(model.t("在系統設定核准", "Approve in System Settings")) {
                            SMAppService.openSystemSettingsLoginItems()
                        }
                    }
                    if let message = model.settingsMessage { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
                Section(model.t("介面", "Interface")) {
                    Picker(model.t("語言", "Language"), selection: $model.preferences.language) {
                        Text("繁體中文（台灣）").tag(Preferences.Language.traditionalChinese)
                        Text("English").tag(Preferences.Language.english)
                    }
                    Picker(model.t("外觀", "Appearance"), selection: $model.preferences.appearance) {
                        Text(model.t("跟隨系統", "System")).tag(Preferences.Appearance.system)
                        Text(model.t("淺色", "Light")).tag(Preferences.Appearance.light)
                        Text(model.t("深色", "Dark")).tag(Preferences.Appearance.dark)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(model.t("一般", "General"), systemImage: "gearshape") }

            Form {
                Section(model.t("推論框架", "Inference frameworks")) {
                    Picker(model.t("框架", "Framework"), selection: $selected.value) {
                        ForEach(ProviderKind.allCases) { Text($0.name).tag($0) }
                    }
                    ProviderEditor(model: model, kind: selected.value).id(selected.value)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label(model.t("服務", "Services"), systemImage: "point.3.connected.trianglepath.dotted") }
        }
        .padding(12)
        .frame(minWidth: 540, minHeight: 555)
        .preferredColorScheme(model.preferences.appearance.colorScheme)
        .onAppear { model.loginStatus = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.loginStatus = SMAppService.mainApp.status
        }
    }
}

private struct ProviderEditor: View {
    let model: DashboardModel
    let kind: ProviderKind
    @StateObject private var draft: ProviderDraft

    init(model: DashboardModel, kind: ProviderKind) {
        self.model = model
        self.kind = kind
        let settings = model.preferences.provider(kind)
        _draft = StateObject(wrappedValue: ProviderDraft(settings: settings, token: model.tokens[kind] ?? ""))
    }

    private var valid: Bool {
        kind.defaultPort == nil || UInt16(draft.port).flatMap { LocalEndpoint(host: draft.host, port: $0) } != nil
    }

    private var canSave: Bool {
        valid && !draft.saving && (!kind.acceptsAPIKey || model.credentialsLoaded)
    }

    private var keychainStatus: String {
        if !model.credentialsLoaded {
            return model.t("正在讀取 macOS 鑰匙圈…", "Reading the macOS Keychain…")
        }
        if model.tokens[kind] == nil {
            return model.t("儲存後，重開 ModelBar 會自動使用此 Key。",
                           "ModelBar will remember the key across restarts after you save.")
        }
        return model.t("已儲存在 macOS 鑰匙圈，重開時會自動使用。清空欄位後儲存即可移除。",
                       "Saved in the macOS Keychain and used automatically on restart. Clear the field and save to remove it.")
    }

    var body: some View {
        Toggle(model.t("啟用偵測", "Enable detection"), isOn: $draft.enabled)
            .disabled(draft.saving)
        if kind.defaultPort != nil {
            TextField(model.t("本機 Host", "Local host"), text: $draft.host)
                .disabled(draft.saving)
            TextField("Port", text: $draft.port)
                .disabled(draft.saving)
            if kind.acceptsAPIKey {
                SecureField("API Key", text: $draft.token)
                    .disabled(!model.credentialsLoaded || draft.saving)
                    .onSubmit(saveSettings)
                    .onChange(of: model.tokens[kind]) { previous, current in
                        if draft.token == (previous ?? "") { draft.token = current ?? "" }
                    }
                if model.credentialErrors[kind] == nil {
                    Text(keychainStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(model.t("支援 localhost、127.0.0.1 和 ::1。", "Supports localhost, 127.0.0.1, and ::1."))
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text(model.t("透過本機程序偵測。", "Uses local process detection."))
                .font(.caption).foregroundStyle(.secondary)
        }
        if !valid {
            Text(model.t("請輸入 loopback Host 與 1–65535 的 Port。", "Use a loopback host and port 1–65535."))
                .font(.caption).foregroundStyle(.red)
        }
        Button(model.t("儲存設定", "Save settings"), action: saveSettings)
            .disabled(!canSave)
        if let error = model.credentialErrors[kind] {
            Text(model.t("鑰匙圈 · ", "Keychain · ") + error)
                .font(.caption).foregroundStyle(.red)
        }
        if draft.saved { Text(model.t("設定已儲存", "Settings saved")).font(.caption).foregroundStyle(.secondary) }
    }

    private func saveSettings() {
        guard canSave else { return }
        draft.saved = false
        draft.saving = true
        let settings = ProviderSettings(enabled: draft.enabled, host: draft.host, port: UInt16(draft.port))
        let token = draft.token
        Task {
            draft.saved = await model.saveProvider(kind, settings: settings, token: token)
            draft.saving = false
        }
    }
}


@MainActor
private final class ProviderDraft: ObservableObject {
    @Published var enabled: Bool
    @Published var host: String
    @Published var port: String
    @Published var token: String
    @Published var saved = false
    @Published var saving = false

    init(settings: ProviderSettings, token: String) {
        enabled = settings.enabled
        host = settings.host
        port = settings.port.map(String.init) ?? ""
        self.token = token
    }
}
